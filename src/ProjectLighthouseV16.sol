// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

/**
 * @title ProjectLighthouseV16
 * @notice Ultra-simplified reputation system for crypto signal callers on Farcaster
 * 
 * Core functionality:
 * - Users make 3 signals per day maximum
 * - Each signal: contract address + direction (false=DOWN, true=UP) + days duration (0-333)
 * - FID is the primary identity primitive (can authorize multiple wallets)
 * - All signal outcomes tracked off-chain using public blockchain data
 */
contract ProjectLighthouseV16 is Ownable, Pausable {
    using ECDSA for bytes32;
    
    // EIP-712 domain
    bytes32 private constant DOMAIN_TYPEHASH = keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant AUTHORIZATION_TYPEHASH = keccak256("Authorization(uint256 fid,address wallet,uint256 deadline)");
    bytes32 private immutable DOMAIN_SEPARATOR;
    
    // Ultra-minimal signal structure
    struct Signal {
        uint256 fid;          // Farcaster ID
        address ca;           // Contract address being predicted
        bool direction;       // false = DOWN, true = UP  
        uint16 duration;      // Duration in days (0-333)
    }
    
    // Storage
    mapping(address => uint256) public authorizedWallets; // wallet => fid
    mapping(uint256 => bool) public bannedFids;
    mapping(address => bool) public bannedWallets;
    mapping(uint256 => Signal) public signals;
    mapping(uint256 => uint256[]) public fidSignals;
    
    // Daily signal tracking (fid => day => count)
    mapping(uint256 => mapping(uint256 => uint8)) public dailySignalCount;
    
    // Configuration
    address public backendSigner;
    uint256 public nextSignalId = 1;
    uint256 public immutable deploymentTimestamp;
    uint8 public constant DAILY_SIGNAL_LIMIT = 3;
    uint16 public constant MAX_DAYS = 333;
    
    // Events
    event WalletAuthorized(uint256 indexed fid, address indexed wallet);
    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed ca,
        bool direction,
        uint16 duration,
        uint256 timestamp
    );
    event FidBanned(uint256 indexed fid);
    event FidUnbanned(uint256 indexed fid);
    event WalletBanned(address indexed wallet);
    event WalletUnbanned(address indexed wallet);
    event BackendSignerUpdated(address indexed oldSigner, address indexed newSigner);
    
    // Errors
    error InvalidFid();
    error InvalidCA();
    error InvalidDirection();
    error InvalidDays();
    error InvalidAuthProof();
    error AuthorizationExpired();
    error FidIsBanned();
    error WalletIsBanned();
    error DailySignalLimitExceeded();
    error ZeroAddress();
    
    constructor(address _backendSigner) Ownable(msg.sender) {
        if (_backendSigner == address(0)) revert ZeroAddress();
        
        backendSigner = _backendSigner;
        deploymentTimestamp = block.timestamp;
        
        DOMAIN_SEPARATOR = keccak256(abi.encode(
            DOMAIN_TYPEHASH,
            keccak256("ProjectLighthouseV16"),
            keccak256("1"),
            block.chainid,
            address(this)
        ));
    }
    
    /**
     * @notice Make a signal about a token's price direction
     * @param ca Token contract address to predict
     * @param direction false for DOWN, true for UP
     * @param duration Duration in days (0-333)
     * @param authData Authorization data (fid, deadline, signature) - empty if already authorized
     */
    function signal(
        address ca,
        bool direction,
        uint16 duration,
        bytes calldata authData
    ) external whenNotPaused {
        // Input validation
        if (ca == address(0) || ca.code.length == 0) revert InvalidCA();
        // No validation needed for boolean direction
        if (duration > MAX_DAYS) revert InvalidDays();
        if (bannedWallets[msg.sender]) revert WalletIsBanned();
        
        uint256 fid;
        
        // Lazy authorization: authorize wallet on first use
        if (authorizedWallets[msg.sender] == 0) {
            if (authData.length == 0) revert InvalidAuthProof();
            
            (uint256 _fid, uint256 deadline, bytes memory signature) = abi.decode(authData, (uint256, uint256, bytes));
            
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
        
        // Check daily signal limit (3 per FID per day)
        uint256 currentDay = getCurrentDay();
        if (dailySignalCount[fid][currentDay] >= DAILY_SIGNAL_LIMIT) {
            revert DailySignalLimitExceeded();
        }
        
        // Create signal with minimal data
        signals[nextSignalId] = Signal({
            fid: fid,
            ca: ca,
            direction: direction,
            duration: duration
        });
        
        // Update indexes and counters
        fidSignals[fid].push(nextSignalId);
        dailySignalCount[fid][currentDay]++;
        
        emit SignalCreated(nextSignalId, fid, ca, direction, duration, block.timestamp);
        nextSignalId++;
    }
    
    /**
     * @notice Get current day number since deployment
     */
    function getCurrentDay() public view returns (uint256) {
        return (block.timestamp - deploymentTimestamp) / 1 days;
    }
    
    /**
     * @notice Get remaining daily signals for a FID
     */
    function getRemainingDailySignals(uint256 fid) external view returns (uint8) {
        uint8 used = dailySignalCount[fid][getCurrentDay()];
        return used >= DAILY_SIGNAL_LIMIT ? 0 : DAILY_SIGNAL_LIMIT - used;
    }
    
    // Admin functions
    function setBackendSigner(address newSigner) external onlyOwner {
        if (newSigner == address(0)) revert ZeroAddress();
        emit BackendSignerUpdated(backendSigner, newSigner);
        backendSigner = newSigner;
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
    
    function getFidSignals(uint256 fid) external view returns (uint256[] memory) {
        return fidSignals[fid];
    }
    
    function getDailySignalCount(uint256 fid, uint256 day) external view returns (uint8) {
        return dailySignalCount[fid][day];
    }
    
    function getCurrentDaySignalCount(uint256 fid) external view returns (uint8) {
        return dailySignalCount[fid][getCurrentDay()];
    }
    
    function isFidBanned(uint256 fid) external view returns (bool) {
        return bannedFids[fid];
    }
    
    function isWalletBanned(address wallet) external view returns (bool) {
        return bannedWallets[wallet];
    }
    
    function getContractStats() external view returns (
        uint256 totalSignals,
        uint256 currentDay,
        uint256 deploymentTime
    ) {
        return (nextSignalId - 1, getCurrentDay(), deploymentTimestamp);
    }
}