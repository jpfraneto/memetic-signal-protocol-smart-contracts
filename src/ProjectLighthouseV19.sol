// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/**
 * ProjectLighthouseV19 
 *
 * - One-time EIP-712 wallet→FID authorization (backend-signed).
 * - signal(): minimal record, daily limit, bans, pausable.
 * - resolveSignal(): resolver applies off-chain computed int256 MFS delta.
 * - batchResolveSignals(): strict, atomic batch resolution (reverts on any bad item).
 * - On-chain state kept tiny:
 *     • signals[signalId] (fid, ca, direction, days, times, resolved, mfsApplied)
 *     • totalMFS[fid] (signed running total)
 * - Everything else (pricing data, decay math, proofs) is off-chain.
 */

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

contract ProjectLighthouseV19 is Ownable, Pausable {
    using ECDSA for bytes32;

    // --------------------------- EIP-712 Domain ---------------------------
    bytes32 private constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant AUTHORIZATION_TYPEHASH =
        keccak256("Authorization(uint256 fid,address wallet,uint256 deadline)");
    bytes32 private immutable DOMAIN_SEPARATOR;

    // ------------------------------ Types --------------------------------
    struct Signal {
        uint256 fid;          // Farcaster ID linked to caller's wallet
        address ca;           // Token contract (must be a contract)
        bool direction;       // false=DOWN, true=UP
        uint32 durationDays;  // [1..365]
        uint64 createdAt;     // creation timestamp
        uint64 expiresAt;     // createdAt + durationDays*86400
        bool resolved;        // set on resolution
        int256 mfsApplied;    // signed delta applied to totalMFS on resolution
    }

    // ----------------------------- Storage -------------------------------
    mapping(address => uint256) public authorizedFidOf; // wallet => fid (multi-wallet per fid allowed)

    mapping(uint256 => bool) public bannedFids;
    mapping(address => bool) public bannedWallets;

    mapping(uint256 => Signal) public signals;        // signalId => Signal
    mapping(uint256 => uint256[]) public fidSignals;  // fid => signalIds
    uint256 public nextSignalId = 1;

    mapping(uint256 => mapping(uint256 => uint8)) public dailyCount; // fid => dayIdx => used

    mapping(uint256 => int256) public totalMFS; // fid => signed total

    address public backendSigner; // signs (fid, wallet, deadline)
    address public resolver;      // allowed to resolve

    uint256 public immutable deploymentTimestamp;
    uint256 public constant DAY_SECONDS = 86400;
    uint256 public constant MAX_DURATION_DAYS = 365;
    uint8   public constant DAILY_SIGNAL_LIMIT = 1;

    // ------------------------------ Events -------------------------------
    event WalletAuthorized(uint256 indexed fid, address indexed wallet);
    event WalletUnauthorized(address indexed wallet);

    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed ca,
        bool direction,
        uint32 durationDays,
        uint64 createdAt,
        uint64 expiresAt
    );

    event SignalResolved(
        uint256 indexed signalId,
        uint256 indexed fid,
        int256 mfsDelta,
        int256 newTotalMFS
    );

    event BackendSignerUpdated(address indexed oldSigner, address indexed newSigner);
    event ResolverUpdated(address indexed oldResolver, address indexed newResolver);
    event FidBanned(uint256 indexed fid);
    event FidUnbanned(uint256 indexed fid);
    event WalletBanned(address indexed wallet);
    event WalletUnbanned(address indexed wallet);

    // ------------------------------- Errors ------------------------------
    error ZeroAddress();
    error InvalidAuth();
    error AuthorizationExpired();
    error InvalidFID();
    error InvalidCA();
    error InvalidDuration();
    error DailyLimitReached();
    error WalletBannedErr();
    error FidBannedErr();
    error NotResolver();
    error SignalNotFound();
    error AlreadyResolved();
    error BadLengths();

    // ---------------------------- Constructor ----------------------------
    constructor(address _backendSigner, address _resolver) Ownable(msg.sender) {
        if (_backendSigner == address(0) || _resolver == address(0)) revert ZeroAddress();
        backendSigner = _backendSigner;
        resolver = _resolver;
        deploymentTimestamp = block.timestamp;

        DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                DOMAIN_TYPEHASH,
                keccak256("ProjectLighthouseV18-Min"),
                keccak256("1"),
                block.chainid,
                address(this)
            )
        );
    }

    // -------------------------- Admin Functions --------------------------
    function setBackendSigner(address newSigner) external onlyOwner {
        if (newSigner == address(0)) revert ZeroAddress();
        emit BackendSignerUpdated(backendSigner, newSigner);
        backendSigner = newSigner;
    }

    function setResolver(address newResolver) external onlyOwner {
        if (newResolver == address(0)) revert ZeroAddress();
        emit ResolverUpdated(resolver, newResolver);
        resolver = newResolver;
    }

    function banFid(uint256 fid) external onlyOwner {
        bannedFids[fid] = true;
        emit FidBanned(fid);
    }

    function unbanFid(uint256 fid) external onlyOwner {
        bannedFids[fid] = false;
        emit FidUnbanned(fid);
    }

    function banWallet(address wallet) external onlyOwner {
        bannedWallets[wallet] = true;
        emit WalletBanned(wallet);
    }

    function unbanWallet(address wallet) external onlyOwner {
        bannedWallets[wallet] = false;
        emit WalletUnbanned(wallet);
    }

    /** Compromise recovery: clears the wallet→FID binding; wallet can re-authorize later. */
    function unauthorizeWallet(address wallet) external onlyOwner {
        authorizedFidOf[wallet] = 0;
        emit WalletUnauthorized(wallet);
    }

    /** Pause blocks signal(); resolve functions stay enabled for ops. */
    function pause() external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }

    // -------------------------- Public Interface -------------------------
    function signal(
        address ca,
        bool direction,
        uint256 durationDays,
        bytes calldata authData
    ) external whenNotPaused {
        if (bannedWallets[msg.sender]) revert WalletBannedErr();
        if (ca == address(0) || ca.code.length == 0) revert InvalidCA();
        if (durationDays == 0 || durationDays > MAX_DURATION_DAYS) revert InvalidDuration();

        // Resolve or set FID (multi-wallet per fid allowed; backend controls who it signs for)
        uint256 fid = authorizedFidOf[msg.sender];
        if (fid == 0) {
            if (authData.length == 0) revert InvalidAuth();
            (uint256 _fid, uint256 deadline, bytes memory signature) =
                abi.decode(authData, (uint256, uint256, bytes));
            if (_fid == 0) revert InvalidFID();
            if (block.timestamp > deadline) revert AuthorizationExpired();
            if (bannedFids[_fid]) revert FidBannedErr();

            bytes32 structHash = keccak256(
                abi.encode(AUTHORIZATION_TYPEHASH, _fid, msg.sender, deadline)
            );
            bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));
            address signer = digest.recover(signature);
            if (signer != backendSigner) revert InvalidAuth();

            authorizedFidOf[msg.sender] = _fid;
            fid = _fid;
            emit WalletAuthorized(fid, msg.sender);
        } else {
            if (bannedFids[fid]) revert FidBannedErr();
        }

        // Enforce daily limit (since deployment epoch)
        uint256 dayIdx = (block.timestamp - deploymentTimestamp) / DAY_SECONDS;
        if (dailyCount[fid][dayIdx] >= DAILY_SIGNAL_LIMIT) revert DailyLimitReached();
        dailyCount[fid][dayIdx] += 1;

        // Safe expiry math (guarded by cap)
        uint64 createdAt = uint64(block.timestamp);
        uint256 addSec = durationDays * DAY_SECONDS;
        uint256 exp = uint256(createdAt) + addSec;
        if (exp > type(uint64).max) revert InvalidDuration(); // defensive
        uint64 expiresAt = uint64(exp);

        // Store signal
        uint256 id = nextSignalId;
        signals[id] = Signal({
            fid: fid,
            ca: ca,
            direction: direction,
            durationDays: uint32(durationDays),
            createdAt: createdAt,
            expiresAt: expiresAt,
            resolved: false,
            mfsApplied: 0
        });

        fidSignals[fid].push(id);
        emit SignalCreated(id, fid, ca, direction, uint32(durationDays), createdAt, expiresAt);

        unchecked { nextSignalId = id + 1; }
    }

    /**
     * @notice Resolve a single signal with a signed MFS delta (off-chain computed).
     * Allowed while paused (ops cleanup).
     */
    function resolveSignal(uint256 signalId, int256 mfsDelta) public {
        if (msg.sender != resolver) revert NotResolver();

        Signal storage sig = signals[signalId];
        if (sig.fid == 0) revert SignalNotFound();
        if (sig.resolved) revert AlreadyResolved();
        if (bannedFids[sig.fid]) revert FidBannedErr(); // policy: block resolution for banned FIDs

        sig.resolved = true;
        sig.mfsApplied = mfsDelta;

        int256 newTotal = totalMFS[sig.fid] + mfsDelta;
        totalMFS[sig.fid] = newTotal;

        emit SignalResolved(signalId, sig.fid, mfsDelta, newTotal);
    }

    /**
     * @notice Strict, atomic batch resolution. Reverts on any invalid entry.
     * @dev Mirrors resolveSignal() checks; if any item fails, the entire tx reverts.
     */
    function batchResolveSignals(uint256[] calldata signalIds, int256[] calldata mfsDeltas) external {
        if (msg.sender != resolver) revert NotResolver();
        if (signalIds.length == 0 || signalIds.length != mfsDeltas.length) revert BadLengths();

        // Validate all first (optional; processing one-by-one would also revert atomically)
        for (uint256 i = 0; i < signalIds.length; i++) {
            Signal storage s = signals[signalIds[i]];
            if (s.fid == 0) revert SignalNotFound();
            if (s.resolved) revert AlreadyResolved();
            if (bannedFids[s.fid]) revert FidBannedErr();
        }

        // Apply
        for (uint256 i = 0; i < signalIds.length; i++) {
            uint256 id = signalIds[i];
            int256 delta = mfsDeltas[i];

            Signal storage sig = signals[id];
            sig.resolved = true;
            sig.mfsApplied = delta;

            int256 newTotal = totalMFS[sig.fid] + delta;
            totalMFS[sig.fid] = newTotal;

            emit SignalResolved(id, sig.fid, delta, newTotal);
        }
    }

    // ------------------------------ Views --------------------------------
    function getFidSignals(uint256 fid) external view returns (uint256[] memory) {
        return fidSignals[fid];
    }

    function getCurrentDay() external view returns (uint256) {
        return (block.timestamp - deploymentTimestamp) / DAY_SECONDS;
    }
}
