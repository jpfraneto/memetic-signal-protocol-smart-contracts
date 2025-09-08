// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

/**
 * @title ProjectLighthouseV15
 * @notice A reputation system for crypto signal callers on Farcaster
 * 
 * This contract allows users to make directional predictions (UP/DOWN) about token prices
 * and builds a public track record of their accuracy over time.
 * 
 * Trust Model:
 * - Backend signer authorizes wallet-FID mappings via EIP-712 signatures
 * - Signal resolution is handled by configurable resolver
 * - Emergency controls allow pausing during incidents
 * 
 * Features:
 * - Users signal predictions about any token price movements
 * - Signals have timeframes (24h to 30 days)  
 * - O(1) reputation statistics tracking
 * - Lazy authorization: users pay for their own participation
 * - Dual ban system for FIDs and wallets
 */
contract ProjectLighthouseV15 is Ownable, Pausable {
    using ECDSA for bytes32;
    
    // EIP-712 domain
    bytes32 private constant DOMAIN_TYPEHASH = keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant AUTHORIZATION_TYPEHASH = keccak256("Authorization(uint32 fid,address wallet,uint256 deadline)");
    bytes32 private immutable DOMAIN_SEPARATOR;
    
    struct Signal {
        uint32 fid;
        address token;
        uint8 direction;       // 0 = DOWN, 1 = UP
        uint8 timeframe;       // 0-100 scale (24h to 30d)
        uint32 createdAt;
        uint32 expiresAt;
        uint8 status;          // 0 = active, 1 = won, 2 = lost
    }
    
    struct FidStats {
        uint32 totalSignals;
        uint32 activeSignals;
        uint32 wonSignals;
        uint32 lostSignals;
    }
    
    // Storage
    mapping(address => uint32) public authorizedWallets; // wallet => fid
    mapping(uint32 => bool) public bannedFids;
    mapping(address => bool) public bannedWallets;
    mapping(uint256 => Signal) public signals;
    mapping(uint32 => uint256[]) public fidSignals;
    mapping(uint32 => FidStats) public fidStats;
    
    // Configuration
    address public resolver;
    address public backendSigner;
    uint256 public nextSignalId = 1;
    uint8 public constant MIN_TIMEFRAME_HOURS = 24;
    uint16 public constant MAX_TIMEFRAME_HOURS = 720;
    uint32 public constant AUTH_DEADLINE_WINDOW = 1 hours;
    
    // Events
    event WalletAuthorized(uint32 indexed fid, address indexed wallet);
    event SignalCreated(
        uint256 indexed signalId,
        uint32 indexed fid,
        address indexed token,
        uint8 direction,
        uint8 timeframe,
        uint32 createdAt,
        uint32 expiresAt
    );
    event SignalResolved(
        uint256 indexed signalId,
        uint32 indexed fid,
        address indexed token,
        uint8 direction,
        uint32 expiresAt,
        bool won
    );
    event FidBanned(uint32 indexed fid);
    event FidUnbanned(uint32 indexed fid);
    event WalletBanned(address indexed wallet);
    event WalletUnbanned(address indexed wallet);
    event ResolverUpdated(address indexed oldResolver, address indexed newResolver);
    event BackendSignerUpdated(address indexed oldSigner, address indexed newSigner);
    
    // Errors
    error InvalidFid();
    error InvalidToken();
    error InvalidDirection();
    error InvalidTimeframe();
    error InvalidAuthProof();
    error AuthorizationExpired();
    error FidIsBanned();
    error WalletIsBanned();
    error FidMismatch();
    error SignalNotFound();
    error SignalNotExpired();
    error SignalAlreadyResolved();
    error UnauthorizedResolver();
    error ZeroAddress();
    
    constructor(address _backendSigner, address _resolver) Ownable(msg.sender) {
        if (_backendSigner == address(0) || _resolver == address(0)) revert ZeroAddress();
        
        backendSigner = _backendSigner;
        resolver = _resolver;
        
        DOMAIN_SEPARATOR = keccak256(abi.encode(
            DOMAIN_TYPEHASH,
            keccak256("ProjectLighthouseV15"),
            keccak256("1"),
            block.chainid,
            address(this)
        ));
    }
    
    /**
     * @notice Make a signal about a token's price direction
     * @param token Token contract address to predict
     * @param direction 0 for DOWN, 1 for UP
     * @param timeframe 0-100 scale for prediction timeframe
     * @param authData Authorization data (fid, deadline, signature) - empty if already authorized
     */
    function signal(
        address token,
        uint8 direction,
        uint8 timeframe,
        bytes calldata authData
    ) external whenNotPaused {
        // Input validation
        if (token == address(0) || token.code.length == 0) revert InvalidToken();
        if (direction > 1) revert InvalidDirection();
        if (timeframe > 100) revert InvalidTimeframe();
        if (bannedWallets[msg.sender]) revert WalletIsBanned();
        
        uint32 fid;
        
        // Lazy authorization: authorize wallet on first use
        if (authorizedWallets[msg.sender] == 0) {
            if (authData.length == 0) revert InvalidAuthProof();
            
            (uint32 _fid, uint256 deadline, bytes memory signature) = abi.decode(authData, (uint32, uint256, bytes));
            
            if (_fid == 0) revert InvalidFid();
            if (block.timestamp > deadline) revert AuthorizationExpired();
            if (bannedFids[_fid]) revert FidIsBanned();
            
            // Verify EIP-712 signature
            bytes32 structHash = keccak256(abi.encode(AUTHORIZATION_TYPEHASH, _fid, msg.sender, deadline));
            bytes32 digest = keccak256(abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash));
            address signer = digest.recover(signature);
            if (signer != backendSigner) revert InvalidAuthProof();
            
            // Store authorization
            authorizedWallets[msg.sender] = _fid;
            fid = _fid;
            emit WalletAuthorized(fid, msg.sender);
        } else {
            fid = authorizedWallets[msg.sender];
            if (bannedFids[fid]) revert FidIsBanned();
        }
        
        // Calculate expiration with ceiling rounding
        uint32 timeframeHours = uint32(MIN_TIMEFRAME_HOURS + 
            ((uint256(timeframe) * (MAX_TIMEFRAME_HOURS - MIN_TIMEFRAME_HOURS) + 50) / 100));
        uint32 expiresAt = uint32(block.timestamp + (timeframeHours * 1 hours));
        
        // Create signal
        signals[nextSignalId] = Signal({
            fid: fid,
            token: token,
            direction: direction,
            timeframe: timeframe,
            createdAt: uint32(block.timestamp),
            expiresAt: expiresAt,
            status: 0
        });
        
        // Update indexes and stats
        fidSignals[fid].push(nextSignalId);
        fidStats[fid].totalSignals++;
        fidStats[fid].activeSignals++;
        
        emit SignalCreated(nextSignalId, fid, token, direction, timeframe, uint32(block.timestamp), expiresAt);
        nextSignalId++;
    }
    
    /**
     * @notice Resolve an expired signal
     */
    function resolveSignal(uint256 signalId, bool won) external {
        if (msg.sender != resolver) revert UnauthorizedResolver();
        
        Signal storage sig = signals[signalId];
        if (sig.fid == 0) revert SignalNotFound();
        if (block.timestamp < sig.expiresAt) revert SignalNotExpired();
        if (sig.status != 0) revert SignalAlreadyResolved();
        
        sig.status = won ? 1 : 2;
        
        // Update stats
        FidStats storage stats = fidStats[sig.fid];
        stats.activeSignals--;
        if (won) {
            stats.wonSignals++;
        } else {
            stats.lostSignals++;
        }
        
        emit SignalResolved(signalId, sig.fid, sig.token, sig.direction, sig.expiresAt, won);
    }
    
    /**
     * @notice Batch resolve multiple signals
     */
    function batchResolveSignals(uint256[] calldata signalIds, bool[] calldata outcomes) external {
        if (msg.sender != resolver) revert UnauthorizedResolver();
        require(signalIds.length == outcomes.length && signalIds.length > 0, "Invalid input");
        
        for (uint256 i = 0; i < signalIds.length; i++) {
            Signal storage sig = signals[signalIds[i]];
            
            if (sig.fid != 0 && block.timestamp >= sig.expiresAt && sig.status == 0) {
                sig.status = outcomes[i] ? 1 : 2;
                
                FidStats storage stats = fidStats[sig.fid];
                stats.activeSignals--;
                if (outcomes[i]) {
                    stats.wonSignals++;
                } else {
                    stats.lostSignals++;
                }
                
                emit SignalResolved(signalIds[i], sig.fid, sig.token, sig.direction, sig.expiresAt, outcomes[i]);
            }
        }
    }
    
    // Admin functions
    function setResolver(address newResolver) external onlyOwner {
        if (newResolver == address(0)) revert ZeroAddress();
        emit ResolverUpdated(resolver, newResolver);
        resolver = newResolver;
    }
    
    function setBackendSigner(address newSigner) external onlyOwner {
        if (newSigner == address(0)) revert ZeroAddress();
        emit BackendSignerUpdated(backendSigner, newSigner);
        backendSigner = newSigner;
    }
    
    function banFid(uint32 fid) external onlyOwner {
        bannedFids[fid] = true;
        emit FidBanned(fid);
    }
    
    function unbanFid(uint32 fid) external onlyOwner {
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
    
    function pause() external onlyOwner {
        _pause();
    }
    
    function unpause() external onlyOwner {
        _unpause();
    }
    
    // View functions
    function getSignal(uint256 signalId) external view returns (Signal memory) {
        return signals[signalId];
    }
    
    function getFidSignals(uint32 fid) external view returns (uint256[] memory) {
        return fidSignals[fid];
    }
    
    function getFidStats(uint32 fid) external view returns (FidStats memory) {
        return fidStats[fid];
    }
    
    function getExpiredSignals(uint256 limit) external view returns (uint256[] memory) {
        uint256[] memory expired = new uint256[](limit);
        uint256 count = 0;
        
        for (uint256 i = nextSignalId > limit ? nextSignalId - limit : 1; i < nextSignalId && count < limit; i++) {
            Signal storage sig = signals[i];
            if (sig.fid != 0 && sig.status == 0 && block.timestamp >= sig.expiresAt) {
                expired[count] = i;
                count++;
            }
        }
        
        uint256[] memory result = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = expired[i];
        }
        return result;
    }
    
    function isFidBanned(uint32 fid) external view returns (bool) {
        return bannedFids[fid];
    }
    
    function isWalletBanned(address wallet) external view returns (bool) {
        return bannedWallets[wallet];
    }
}