// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/**
 * @title Memetic Signal Protocol
 * @notice A reputation system for cryptocurrency signal callers on Farcaster
 * @dev This contract allows users to make directional predictions about cryptocurrency price movements
 *      and builds a public track record of their accuracy over time using the Memetic Footprint Score (MFS) scoring system.
 * @dev This contract was written and deployed by @jpfraneto.eth
 * 
 * ============================================================================
 *                            MEMETIC SIGNAL PROTOCOL (MSP)
 * ============================================================================
 * 
 * This protocol is specifically designed for the memetic economy - focusing on memecoins
 * and microcap tokens where percentage-based price movements are more meaningful than
 * absolute dollar changes. The scoring system rewards prediction accuracy on volatile
 * assets with exponential time decay.
 * 
 * MFS CALCULATION FORMULA (Backend):
 * ═══════════════════════════════════
 * 
 * MFS = abs((exitMC - entryMC) / entryMC) * 1000 * correctnessMultiplier * e^(-λ×(days-1))
 * 
 * Where:
 * • exitMC = Final market cap when signal duration is over
 * • entryMC = Initial market cap when signal was created  
 * • correctnessMultiplier = +1 if prediction correct, -1 if wrong
 * • λ = 0.088 (decay constant - favors shorter-term accuracy)
 * • days = signal duration in days
 * 
 * EXAMPLES:
 * ────────────────────────────────────
 * 
 * 1-Day Signal: $50M → $100M (100% gain), Direction UP ✓
 *   MFS = abs((100-50)/50) * 1000 * 1 * e^(-0.088*0) = +1000 points
 * 
 * 30-Day Signal: $10M → $50M (400% gain), Direction UP ✓  
 *   MFS = abs((50-10)/10) * 1000 * 1 * e^(-0.088*29) = +328 points
 * 
 * 7-Day Signal: $200M → $100M (50% loss), Direction UP ✗
 *   MFS = abs((100-200)/200) * 1000 * (-1) * e^(-0.088*6) = -296 points
 * 
 * TEMPORAL WEIGHT DISTRIBUTION:
 * ─────────────────────────────
 * • 1 day:   1.000x multiplier (full reward) - e^(-0.088×0) = 1.0
 * • 7 days:  0.591x multiplier - e^(-0.088×6) = 0.591  
 * • 30 days: 0.082x multiplier - e^(-0.088×29) = 0.082
 * • 90 days: 0.0004x multiplier - e^(-0.088×89) = 0.0004 (heavily discounted)
 * 
 * This creates strong incentives for short-term accuracy while still allowing
 * longer predictions with diminishing rewards.
 * 
 * ============================================================================
 *                              CORE MECHANICS
 * ============================================================================
 * 
 * DAILY SIGNAL SYSTEM:
 * • Users can make one prediction per day (UTC midnight reset)
 * • Each signal predicts UP or DOWN direction for any token
 * • Signal duration ranges from 1 to 365 days
 * • Signals store initial market cap for MFS calculation
 * 
 * AUTHORIZATION SYSTEM:
 * • EIP-712 signed authorization links wallets to Farcaster IDs
 * • Backend signer controls who can participate
 * • Multi-wallet support per FID allowed
 * 
 * RESOLUTION SYSTEM:
 * • Backend resolves signals after duration expires
 * • MFS calculation done off-chain for gas efficiency
 * • Owner can manually update signals for data corrections (with audit trail)
 * 
 * BANNED FID POLICY:
 * • Banned FIDs cannot create new signals
 * • Existing signals from banned FIDs cannot be resolved (prevents score manipulation)
 * • This design choice prioritizes integrity over completeness
 * • Owner can manually resolve via manuallyUpdateSignal if needed for cleanup
 * 
 * REPUTATION TRACKING:
 * • totalMFS[fid] tracks cumulative score per user
 * • All signals permanently stored for transparency
 * • Manual updates logged with events for auditability
 * 
 * GOVERNANCE & TRUST MODEL:
 * • Owner has manual update power for data corrections (requires reason + unpaused state)
 * • Resolver has signal resolution power (automated backend process)
 * • BackendSigner controls authorization (determines who can participate)
 * • Emergency pause mechanism protects against incidents
 * 
 * ============================================================================
 * DISCLAIMER:
 * --------------------------------------------------------------------------
 * This MVP does not cryptographically bind `entryMarketCap` (or other
 * per-signal data) to the backend via EIP-712 signatures. Instead, the
 * resolver/owner remains the authoritative source of truth for MFS scoring.
 *
 * Implications:
 * - The `entryMarketCap` value stored on-chain is user-supplied metadata and
 *   MUST NOT be relied on for scoring or audits.
 * - Actual MFS calculations are performed off-chain by the resolver using
 *   canonical price data. The resolver emits the final, authoritative score.
 * - Abuse prevention is enforced through daily limits, ban/unban mechanics,
 *   and pausing powers.
 *
 * Rationale:
 * - Simpler UX: no extra backend signature required per signal.
 * - Faster shipping: acceptable given resolver-authoritative model.
 *
 * Future Upgrade Path:
 * - Per-signal EIP-712 signatures (binding entryMarketCap, token, duration,
 *   etc.) can be added later to harden cryptographic guarantees.
 * - Detailed resolution events should be emitted to preserve transparency.
 *
 * By design, integrity relies on the backend signer and resolver authority.
 * This tradeoff is acceptable for the initial release.
 * --------------------------------------------------------------------------
 */

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

contract MemeticSignalProtocol is Ownable, Pausable {
    using ECDSA for bytes32;

    // --------------------------- EIP-712 Domain ---------------------------
    bytes32 private constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant AUTHORIZATION_TYPEHASH =
        keccak256("Authorization(uint256 fid,address wallet,uint256 deadline)");
    bytes32 private immutable DOMAIN_SEPARATOR;

    // ------------------------------ Types --------------------------------
    struct Signal {
        uint256 fid;           // Farcaster ID of signal creator
        uint256 entryMarketCap; // Market cap in USD when signal created
        int256 mfsDelta;       // MFS delta applied to user's total score
        address token;         // Token contract address being predicted
        uint64 createdAt;      // Creation timestamp
        uint64 expiresAt;      // Expiration timestamp
        uint32 durationDays;   // Signal duration in days [1-365]
        bool resolved;         // Whether signal has been resolved
        bool manuallyUpdated;  // Whether owner has manually updated this signal
        bool direction;        // false = DOWN, true = UP
    }

    // ----------------------------- Storage -------------------------------
    mapping(address => uint256) public authorizedFidOf; // wallet => fid
    mapping(uint256 => bool) public bannedFids;
    mapping(address => bool) public bannedWallets;

    mapping(uint256 => Signal) public signals;          // signalId => Signal
    mapping(uint256 => uint256[]) public fidSignals;    // fid => signalIds array
    uint256 public nextSignalId = 1;

    mapping(uint256 => mapping(uint256 => uint8)) public dailyCount; // fid => dayIdx => signalCount
    mapping(uint256 => int256) public totalMFS;         // fid => cumulative MFS score

    address public backendSigner;    // Signs wallet authorization
    address public resolver;         // Resolves signals
    
    uint256 public immutable deploymentTimestamp;
    uint256 public constant DAY_SECONDS = 86400;
    uint256 public constant MAX_DURATION_DAYS = 365;
    uint8   public constant DAILY_SIGNAL_LIMIT = 1;
    uint256 public constant MAX_BATCH = 100;

    // ------------------------------ Events -------------------------------
    event WalletAuthorized(uint256 indexed fid, address indexed wallet);
    event WalletUnauthorized(address indexed wallet);

    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed token,
        bool direction,
        uint32 durationDays,
        uint256 entryMarketCap,
        uint64 createdAt,
        uint64 expiresAt
    );

    event SignalResolved(
        uint256 indexed signalId,
        uint256 indexed fid,
        int256 mfsDelta,
        int256 newTotalMFS
    );
    

    event SignalManuallyUpdated(
        uint256 indexed signalId,
        uint256 indexed fid,
        uint256 oldEntryMarketCap,
        uint256 newEntryMarketCap,
        int256 oldMfsDelta,
        int256 newMfsDelta,
        int256 newTotalMFS,
        string reason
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
    error InvalidToken();
    error InvalidDuration();
    error InvalidMarketCap();
    error DailyLimitReached();
    error WalletBannedErr();
    error FidBannedErr();
    error NotResolver();
    error SignalNotFound();
    error AlreadyResolved();
    error BadLengths();
    error NotExpired();
    error TooBig();

    // ---------------------------- Constructor ----------------------------
    constructor() Ownable(msg.sender) {
        backendSigner = msg.sender;
        resolver = msg.sender;
        deploymentTimestamp = block.timestamp;

        DOMAIN_SEPARATOR = keccak256(
            abi.encode(
                DOMAIN_TYPEHASH,
                keccak256("MemeticSignalProtocol"),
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

    function unauthorizeWallet(address wallet) external onlyOwner {
        authorizedFidOf[wallet] = 0;
        emit WalletUnauthorized(wallet);
    }

    function pause() external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }

    /**
     * @notice Manually update a signal's entry market cap and/or MFS score
     * @dev Owner-only function for correcting data errors. Updates totalMFS accordingly.
     *      Requires contract to be unpaused for transparency and governance.
     * @param signalId The signal to update
     * @param newEntryMarketCap New entry market cap (0 to keep unchanged)
     * @param newMfsDelta New MFS delta (pass current value if no change)
     * @param reason Human-readable reason for the manual update (for audit trail)
     */
    function manuallyUpdateSignal(
        uint256 signalId,
        uint256 newEntryMarketCap,
        int256 newMfsDelta,
        string calldata reason
    ) external onlyOwner whenNotPaused {
        Signal storage sig = signals[signalId];
        if (sig.fid == 0) revert SignalNotFound();

        uint256 oldEntryMarketCap = sig.entryMarketCap;
        int256 oldMfsDelta = sig.mfsDelta;

        // Update entry market cap if provided
        if (newEntryMarketCap > 0 || newEntryMarketCap > 1e16) {
            sig.entryMarketCap = newEntryMarketCap;
        }

        // Always update MFS (even if same value for consistency)
        if (sig.resolved) {
            // Remove old MFS and apply new MFS
            totalMFS[sig.fid] = totalMFS[sig.fid] - oldMfsDelta + newMfsDelta;
        }
        sig.mfsDelta = newMfsDelta;
        sig.manuallyUpdated = true;

        emit SignalManuallyUpdated(
            signalId,
            sig.fid,
            oldEntryMarketCap,
            sig.entryMarketCap,
            oldMfsDelta,
            newMfsDelta,
            totalMFS[sig.fid],
            reason
        );
    }

    // -------------------------- Public Interface -------------------------
    /**
     * @notice Create a new memecoin price prediction signal
     * @param token Token contract address to predict
     * @param direction true for UP, false for DOWN
     * @param durationDays Signal duration in days [1-365]
     * @param entryMarketCap Current market cap in USD (integer, no decimals)
     * @param authData Authorization data (fid, deadline, signature) - empty if already authorized
     */
    function signal(
        address token,
        bool direction,
        uint32 durationDays,
        uint256 entryMarketCap,
        bytes calldata authData
    ) external whenNotPaused {
        if (bannedWallets[msg.sender]) revert WalletBannedErr();
        if (token == address(0) || token.code.length == 0) revert InvalidToken();
        if (durationDays == 0 || durationDays > MAX_DURATION_DAYS) revert InvalidDuration();
        if (entryMarketCap == 0 || entryMarketCap > 1e16) revert InvalidMarketCap();

        // Resolve or authorize FID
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

        // Enforce daily limit (UTC midnight reset)
        uint256 dayIdx = block.timestamp / DAY_SECONDS;
        if (dailyCount[fid][dayIdx] >= DAILY_SIGNAL_LIMIT) revert DailyLimitReached();
        dailyCount[fid][dayIdx] += 1;

        // Calculate expiration timestamp
        uint64 createdAt = uint64(block.timestamp);
        uint256 expireTime = uint256(createdAt) + (durationDays * DAY_SECONDS);
        if (expireTime > type(uint64).max) revert InvalidDuration();
        uint64 expiresAt = uint64(expireTime);

        // Create signal
        uint256 id = nextSignalId;
        signals[id] = Signal({
            fid: fid,
            token: token,
            direction: direction,
            durationDays: durationDays,
            entryMarketCap: entryMarketCap,
            createdAt: createdAt,
            expiresAt: expiresAt,
            resolved: false,
            mfsDelta: 0,
            manuallyUpdated: false
        });

        fidSignals[fid].push(id);
        emit SignalCreated(id, fid, token, direction, durationDays, entryMarketCap, createdAt, expiresAt);

        unchecked { nextSignalId = id + 1; }
    }

    /**
     * @notice Resolve a signal with calculated MFS delta
     * @param signalId Signal to resolve
     * @param mfsDelta Calculated MFS score (positive if correct, negative if wrong)
     */
    function resolveSignal(uint256 signalId, int256 mfsDelta) public whenNotPaused {
        if (msg.sender != resolver) revert NotResolver();
        
        Signal storage sig = signals[signalId];
        if (sig.fid == 0) revert SignalNotFound();
        if (sig.resolved) revert AlreadyResolved();
        if (block.timestamp < sig.expiresAt) revert NotExpired();
        if (bannedFids[sig.fid]) revert FidBannedErr();

        sig.resolved = true;
        sig.mfsDelta = mfsDelta;

        int256 newTotal = totalMFS[sig.fid] + mfsDelta;
        totalMFS[sig.fid] = newTotal;

        emit SignalResolved(signalId, sig.fid, mfsDelta, newTotal);
    }

    /**
     * @notice Batch resolve multiple signals atomically
     * @param signalIds Array of signal IDs to resolve
     * @param mfsDeltas Array of MFS deltas corresponding to each signal
     */
    function batchResolveSignals(uint256[] calldata signalIds, int256[] calldata mfsDeltas) external whenNotPaused {
        if (msg.sender != resolver) revert NotResolver();
        if (signalIds.length == 0 || signalIds.length != mfsDeltas.length) revert BadLengths();
        if (signalIds.length > MAX_BATCH) revert TooBig();

        // Validate all signals first
        for (uint256 i = 0; i < signalIds.length; i++) {
            Signal storage s = signals[signalIds[i]];
            if (s.fid == 0) revert SignalNotFound();
            if (s.resolved) revert AlreadyResolved();
            if (bannedFids[s.fid]) revert FidBannedErr();
            if (block.timestamp < s.expiresAt) revert NotExpired();
        }

        // Apply resolutions
        for (uint256 i = 0; i < signalIds.length; i++) {
            uint256 id = signalIds[i];
            int256 mfsDelta = mfsDeltas[i];

            Signal storage sig = signals[id];
            sig.resolved = true;
            sig.mfsDelta = mfsDelta;

            int256 newTotal = totalMFS[sig.fid] + mfsDelta;
            totalMFS[sig.fid] = newTotal;

            emit SignalResolved(id, sig.fid, mfsDelta, newTotal);
        }
    }

    // ------------------------------ Views --------------------------------
    function getFidSignals(uint256 fid) external view returns (uint256[] memory) {
        return fidSignals[fid];
    }

    function getCurrentDay() public view returns (uint256) {
        return block.timestamp / DAY_SECONDS;
    }

    function getSignal(uint256 signalId) external view returns (Signal memory) {
        return signals[signalId];
    }

    function getDailySignalCount(uint256 fid, uint256 dayIdx) external view returns (uint8) {
        return dailyCount[fid][dayIdx];
    }

    function canSignalToday(uint256 fid) external view returns (bool) {
        uint256 currentDay = getCurrentDay();
        return dailyCount[fid][currentDay] < DAILY_SIGNAL_LIMIT;
    }

    function unauthorizeSelf() external {
        authorizedFidOf[msg.sender] = 0;
        emit WalletUnauthorized(msg.sender);
    }

    function getFidSignalsRange(uint256 fid, uint256 start, uint256 size) external view returns (uint256[] memory) {
        uint256[] memory userSignalIds = fidSignals[fid];
        if (start >= userSignalIds.length) {
            return new uint256[](0);
        }
        
        uint256 end = start + size;
        if (end > userSignalIds.length) {
            end = userSignalIds.length;
        }
        
        uint256[] memory result = new uint256[](end - start);
        for (uint256 i = start; i < end; i++) {
            result[i - start] = userSignalIds[i];
        }
        
        return result;
    }
}