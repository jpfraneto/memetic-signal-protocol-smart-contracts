// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

/**
 * @title ProjectLighthouseV17 - Production Memetic Layer Protocol
 * @notice The definitive reputation system with onchain Memetic Footprint Scores
 * 
 * DEPLOYED: Monday, September 8th, 2025 at 2pm Chile Time
 * 
 * This is the production-ready contract that tracks crypto signal accuracy and builds
 * onchain reputation scores through the Memetic Footprint Score (MFS) system.
 * 
 * KEY FEATURES:
 * - Ultra-simple signaling: address + direction (boolean) + duration (days)
 * - 1 signal per FID per day maximum
 * - Onchain Memetic Footprint Score tracking
 * - Exponential decay system (lambda = 0.888, 1 day = 1.0 multiplier)
 * - Backend processes signals after expiration and updates MFS
 * - Complete historical thread of all user signals onchain
 * 
 * MFS CALCULATION:
 * - Each signal contributes to MFS after being processed
 * - Decay factor: exp(-elapsed_time * ln(1/0.888) / 1_day)
 * - MFS accumulates over time as the sum of all processed signals
 * - Higher MFS = better historical prediction accuracy with recency weighting
 */
contract ProjectLighthouseV17 is Ownable, Pausable {
    using ECDSA for bytes32;
    
    // EIP-712 domain
    bytes32 private constant DOMAIN_TYPEHASH = keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant AUTHORIZATION_TYPEHASH = keccak256("Authorization(uint256 fid,address wallet,uint256 deadline)");
    bytes32 private immutable DOMAIN_SEPARATOR;
    
    // Core signal structure - optimized for MFS calculations
    struct Signal {
        uint256 fid;          // Farcaster ID
        address ca;           // Contract address being predicted
        bool direction;       // false = DOWN, true = UP  
        uint256 duration;     // Duration in days (unlimited)
        uint64 timestamp;     // When signal was created
        uint64 expiresAt;     // When signal expires (timestamp + duration * 1 days)
        bool isProcessed;     // Whether MFS has been calculated for this signal
        bool isCorrect;       // Whether prediction was correct (only valid if processed)
    }
    
    // MFS tracking structure for detailed analytics
    struct MFSData {
        uint256 totalMFS;           // Current total MFS
        uint256 totalSignals;       // Total signals created
        uint256 processedSignals;   // Signals that have been processed
        uint256 correctSignals;     // Signals that were correct
        uint64 lastUpdated;         // Last time MFS was updated
    }
    
    // Storage
    mapping(address => uint256) public authorizedWallets; // wallet => fid
    mapping(uint256 => bool) public bannedFids;
    mapping(address => bool) public bannedWallets;
    mapping(uint256 => Signal) public signals;
    mapping(uint256 => uint256[]) public fidSignals;
    
    // === MEMETIC FOOTPRINT SCORE SYSTEM ===
    mapping(uint256 => uint256) public memeticFootprintScore; // fid => MFS (the core mapping!)
    mapping(uint256 => MFSData) public mfsData; // fid => detailed MFS data
    
    // Daily signal tracking (fid => day => count)
    mapping(uint256 => mapping(uint256 => uint8)) public dailySignalCount;
    
    // Configuration
    address public backendSigner;
    address public mfsProcessor;     // Address authorized to process signals and update MFS
    uint256 public nextSignalId = 1;
    uint256 public immutable deploymentTimestamp;
    uint8 public constant DAILY_SIGNAL_LIMIT = 1;
    
    // MFS Constants
    uint256 public constant MFS_PRECISION = 1e18;     // 18 decimal precision for MFS
    uint256 public constant LAMBDA_INVERSE = 1126761280654; // ln(1/0.888) * 1e18 for decay calculation
    uint256 public constant DAY_SECONDS = 86400;      // Seconds in a day
    
    // Events
    event WalletAuthorized(uint256 indexed fid, address indexed wallet);
    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed ca,
        bool direction,
        uint256 duration,
        uint64 timestamp,
        uint64 expiresAt
    );
    event SignalProcessed(
        uint256 indexed signalId,
        uint256 indexed fid,
        bool isCorrect,
        uint256 mfsContribution,
        uint256 newTotalMFS
    );
    event MFSUpdated(
        uint256 indexed fid,
        uint256 oldMFS,
        uint256 newMFS,
        uint256 processedSignals,
        uint256 correctSignals
    );
    event MFSProcessorUpdated(address indexed oldProcessor, address indexed newProcessor);
    event FidBanned(uint256 indexed fid);
    event FidUnbanned(uint256 indexed fid);
    event WalletBanned(address indexed wallet);
    event WalletUnbanned(address indexed wallet);
    event BackendSignerUpdated(address indexed oldSigner, address indexed newSigner);
    
    // Errors
    error InvalidFid();
    error InvalidCA();
    error InvalidDays();
    error InvalidAuthProof();
    error AuthorizationExpired();
    error FidIsBanned();
    error WalletIsBanned();
    error DailySignalLimitExceeded();
    error SignalNotFound();
    error SignalNotExpired();
    error SignalAlreadyProcessed();
    error UnauthorizedMFSProcessor();
    error ZeroAddress();
    
    constructor(address _backendSigner, address _mfsProcessor) Ownable(msg.sender) {
        if (_backendSigner == address(0) || _mfsProcessor == address(0)) revert ZeroAddress();
        
        backendSigner = _backendSigner;
        mfsProcessor = _mfsProcessor;
        deploymentTimestamp = block.timestamp;
        
        DOMAIN_SEPARATOR = keccak256(abi.encode(
            DOMAIN_TYPEHASH,
            keccak256("ProjectLighthouseV17"),
            keccak256("1"),
            block.chainid,
            address(this)
        ));
    }
    
    /**
     * @notice Make a signal about a token's price direction - THE CORE ACTION
     * @param ca Token contract address to predict
     * @param direction false for DOWN, true for UP
     * @param duration Duration in days (unlimited)
     * @param authData Authorization data (fid, deadline, signature) - empty if already authorized
     */
    function signal(
        address ca,
        bool direction,
        uint256 duration,
        bytes calldata authData
    ) external whenNotPaused {
        // Input validation
        if (ca == address(0) || ca.code.length == 0) revert InvalidCA();
        if (duration == 0) revert InvalidDays();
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
        
        // Check daily signal limit (1 per FID per day)
        uint256 currentDay = getCurrentDay();
        if (dailySignalCount[fid][currentDay] >= DAILY_SIGNAL_LIMIT) {
            revert DailySignalLimitExceeded();
        }
        
        // Calculate expiration timestamp
        uint64 timestamp = uint64(block.timestamp);
        uint64 expiresAt = timestamp + uint64(duration * DAY_SECONDS);
        
        // Create signal with timestamp for MFS calculations
        signals[nextSignalId] = Signal({
            fid: fid,
            ca: ca,
            direction: direction,
            duration: duration,
            timestamp: timestamp,
            expiresAt: expiresAt,
            isProcessed: false,
            isCorrect: false
        });
        
        // Update indexes and counters
        fidSignals[fid].push(nextSignalId);
        dailySignalCount[fid][currentDay]++;
        
        // Update MFS data
        mfsData[fid].totalSignals++;
        
        emit SignalCreated(nextSignalId, fid, ca, direction, duration, timestamp, expiresAt);
        nextSignalId++;
    }
    
    /**
     * @notice Process expired signal and update MFS (backend only)
     * @param signalId Signal to process
     * @param isCorrect Whether the prediction was correct
     */
    function processSignal(uint256 signalId, bool isCorrect) external {
        if (msg.sender != mfsProcessor) revert UnauthorizedMFSProcessor();
        
        Signal storage sig = signals[signalId];
        if (sig.fid == 0) revert SignalNotFound();
        if (block.timestamp < sig.expiresAt) revert SignalNotExpired();
        if (sig.isProcessed) revert SignalAlreadyProcessed();
        
        // Mark as processed
        sig.isProcessed = true;
        sig.isCorrect = isCorrect;
        
        // Calculate MFS contribution with exponential decay
        uint256 mfsContribution = calculateMFSContribution(sig.expiresAt, isCorrect);
        
        // Update user's MFS
        uint256 fid = sig.fid;
        uint256 oldMFS = memeticFootprintScore[fid];
        uint256 newMFS = oldMFS + mfsContribution;
        memeticFootprintScore[fid] = newMFS;
        
        // Update detailed MFS data
        MFSData storage data = mfsData[fid];
        data.totalMFS = newMFS;
        data.processedSignals++;
        if (isCorrect) {
            data.correctSignals++;
        }
        data.lastUpdated = uint64(block.timestamp);
        
        emit SignalProcessed(signalId, fid, isCorrect, mfsContribution, newMFS);
        emit MFSUpdated(fid, oldMFS, newMFS, data.processedSignals, data.correctSignals);
    }
    
    /**
     * @notice Batch process multiple expired signals (gas optimized)
     * @param signalIds Array of signal IDs to process
     * @param results Array of whether each prediction was correct
     */
    function batchProcessSignals(uint256[] calldata signalIds, bool[] calldata results) external {
        if (msg.sender != mfsProcessor) revert UnauthorizedMFSProcessor();
        require(signalIds.length == results.length && signalIds.length > 0, "Invalid input");
        
        for (uint256 i = 0; i < signalIds.length; i++) {
            uint256 signalId = signalIds[i];
            Signal storage sig = signals[signalId];
            
            // Skip invalid or already processed signals
            if (sig.fid == 0 || block.timestamp < sig.expiresAt || sig.isProcessed) {
                continue;
            }
            
            // Process signal
            sig.isProcessed = true;
            sig.isCorrect = results[i];
            
            // Calculate and add MFS contribution
            uint256 mfsContribution = calculateMFSContribution(sig.expiresAt, results[i]);
            uint256 fid = sig.fid;
            uint256 oldMFS = memeticFootprintScore[fid];
            uint256 newMFS = oldMFS + mfsContribution;
            memeticFootprintScore[fid] = newMFS;
            
            // Update detailed MFS data
            MFSData storage data = mfsData[fid];
            data.totalMFS = newMFS;
            data.processedSignals++;
            if (results[i]) {
                data.correctSignals++;
            }
            data.lastUpdated = uint64(block.timestamp);
            
            emit SignalProcessed(signalId, fid, results[i], mfsContribution, newMFS);
        }
    }
    
    /**
     * @notice Calculate MFS contribution for a signal with exponential decay
     * @param expiresAt When the signal expired
     * @param isCorrect Whether the prediction was correct
     * @return MFS contribution (scaled by MFS_PRECISION)
     */
    function calculateMFSContribution(uint64 expiresAt, bool isCorrect) public view returns (uint256) {
        if (!isCorrect) return 0; // No MFS for incorrect predictions
        
        // Calculate elapsed time since signal expiration
        uint256 elapsed = block.timestamp - expiresAt;
        
        // Base MFS for correct prediction
        uint256 baseMFS = 1000 * MFS_PRECISION; // 1000 MFS base score
        
        // Apply exponential decay: exp(-elapsed_time * ln(1/0.888) / 1_day)
        // Using approximation for gas efficiency: decay ≈ 1 / (1 + elapsed * LAMBDA_INVERSE / DAY_SECONDS)
        uint256 decayFactor = MFS_PRECISION * DAY_SECONDS / (DAY_SECONDS + (elapsed * LAMBDA_INVERSE / MFS_PRECISION));
        
        return (baseMFS * decayFactor) / MFS_PRECISION;
    }
    
    /**
     * @notice Get current day number since deployment
     */
    function getCurrentDay() public view returns (uint256) {
        return (block.timestamp - deploymentTimestamp) / DAY_SECONDS;
    }
    
    /**
     * @notice Get user's complete MFS profile
     * @param fid Farcaster ID
     * @return totalMFS Current total MFS
     * @return totalSignals Total signals created
     * @return processedSignals Signals that have been processed
     * @return correctSignals Signals that were correct
     * @return accuracy Accuracy percentage (basis points, 10000 = 100%)
     * @return lastUpdated When MFS was last updated
     */
    function getMFSProfile(uint256 fid) external view returns (
        uint256 totalMFS,
        uint256 totalSignals,
        uint256 processedSignals,
        uint256 correctSignals,
        uint256 accuracy,
        uint64 lastUpdated
    ) {
        totalMFS = memeticFootprintScore[fid];
        MFSData memory data = mfsData[fid];
        totalSignals = data.totalSignals;
        processedSignals = data.processedSignals;
        correctSignals = data.correctSignals;
        accuracy = processedSignals > 0 ? (correctSignals * 10000) / processedSignals : 0;
        lastUpdated = data.lastUpdated;
    }
    
    /**
     * @notice Get remaining daily signals for a FID
     */
    function getRemainingDailySignals(uint256 fid) external view returns (uint8) {
        uint8 used = dailySignalCount[fid][getCurrentDay()];
        return used >= DAILY_SIGNAL_LIMIT ? 0 : DAILY_SIGNAL_LIMIT - used;
    }
    
    /**
     * @notice Get unprocessed signals that are ready for MFS calculation
     * @param limit Maximum number of signals to return
     */
    function getUnprocessedSignals(uint256 limit) external view returns (uint256[] memory) {
        uint256[] memory unprocessed = new uint256[](limit);
        uint256 count = 0;
        
        // Look through recent signals for unprocessed ones
        uint256 start = nextSignalId > limit ? nextSignalId - limit : 1;
        for (uint256 i = start; i < nextSignalId && count < limit; i++) {
            Signal storage sig = signals[i];
            if (sig.fid != 0 && !sig.isProcessed && block.timestamp >= sig.expiresAt) {
                unprocessed[count] = i;
                count++;
            }
        }
        
        // Resize array to actual count
        uint256[] memory result = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = unprocessed[i];
        }
        return result;
    }
    
    // Admin functions
    function setMFSProcessor(address newProcessor) external onlyOwner {
        if (newProcessor == address(0)) revert ZeroAddress();
        emit MFSProcessorUpdated(mfsProcessor, newProcessor);
        mfsProcessor = newProcessor;
    }
    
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
        uint256 deploymentTime,
        address mfsProcessorAddress,
        address backendSignerAddress
    ) {
        return (
            nextSignalId - 1, 
            getCurrentDay(), 
            deploymentTimestamp,
            mfsProcessor,
            backendSigner
        );
    }
}