// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title Project Lighthouse V12 - Subscription-Based Signal Protocol  
 * @notice Gas-optimized daily prediction system with USDC subscription model
 * @dev Evolution of V11 with subscription system and optimized data structures
 * 
 * ============================================================================
 *                              SYSTEM OVERVIEW
 * ============================================================================
 * 
 * CORE MECHANICS:
 * - Users create accounts and can subscribe for 8 USDC (30 days unlimited access)
 * - Free users: 88-second sessions, 1 retry with JBM token per day
 * - Subscribers: No session limits, unlimited signal submissions
 * - Each signal predicts 8 tokens (contract address + binary direction + market cap)
 * - Binary direction: 0 = DOWN, 1 = UP
 * - Market cap: max 1 trillion USD (1e12), scaled by 1e6 for precision
 * 
 * GAS OPTIMIZATIONS:
 * - Packed structs to reduce storage slots
 * - Binary direction (uint8) instead of enum
 * - Simplified market cap representation
 * - Removed unnecessary metadata fields
 * 
 * ============================================================================
 */
contract ProjectLighthouseV12 is Ownable {
    
    // Binary direction: 0 = DOWN, 1 = UP
    uint8 constant DOWN = 0;
    uint8 constant UP = 1;
    
    enum Status { ACTIVE, WON, LOST, EXPIRED }
    
    /**
     * @notice Gas-optimized user account (packed into single slot where possible)
     */
    struct Account {
        uint256 fid;                // Farcaster ID
        uint64 createdAt;          // Timestamp (sufficient until year 584,942,417,355)
        bool isBanned;             // Ban status
        bool isSubscriber;         // Subscription status
        // Total: 32 + 8 + 1 + 1 = 42 bytes (fits in 2 slots: 32 + 10 bytes)
    }
    
    /**
     * @notice Gas-optimized token prediction
     */
    struct TokenPrediction {
        address ca;                // Contract address (20 bytes)
        uint64 mc;                // Market cap in millions USD (max ~18 trillion, sufficient)
        uint8 direction;          // Binary: 0 = DOWN, 1 = UP (1 byte)
        // Total: 20 + 8 + 1 = 29 bytes (fits in single 32-byte slot with 3 bytes padding)
    }
    
    /**
     * @notice Gas-optimized daily signal
     */
    struct Signal {
        uint256 fid;                           // Farcaster ID
        TokenPrediction[8] tokens;             // 8 token predictions
        uint64 createdAt;                      // Creation timestamp
        uint64 expiresAt;                      // Expiration timestamp  
        uint8 correctPredictions;              // Score 0-8
        Status status;                         // Current status
        // Packed: fid(32) + tokens(8*32=256) + createdAt(8) + expiresAt(8) + correctPredictions(1) + status(1) = ~306 bytes
    }
    
    /**
     * @notice Session structure (unchanged for compatibility)
     */
    struct Session {
        address user;
        uint256 fid;
        uint64 startTime;
        bool isActive;
        bool usedRetry;
    }
    
    // Core storage
    mapping(address => Account) public accounts;
    mapping(uint256 => address) public fidToAddress;
    mapping(uint256 => Signal) public signals;
    mapping(uint256 => uint256[]) public userSignals;
    
    // Subscription tracking
    mapping(address => uint64) public subscriptionExpiry;
    
    // Daily tracking (simplified)
    mapping(address => uint32) public lastSignalDay;    // Using uint32 for day numbers (sufficient for ~11M years)
    mapping(address => bool) public usedRetryToday;
    mapping(address => bool) public submittedSignalToday;
    
    // Current session
    Session public currentSession;
    
    // Counters
    uint256 public nextSignalId = 1;
    uint256 public totalSignals;
    uint256 public totalAccounts;
    
    // Constants
    uint256 public constant SESSION_DURATION = 88 seconds;
    uint256 public constant MAX_USERNAME_LENGTH = 20;
    uint256 public constant SUBSCRIPTION_PRICE = 8e6;        // 8 USDC (6 decimals)  
    uint256 public constant SUBSCRIPTION_DURATION = 30 days;
    uint256 public constant MAX_MARKET_CAP = 1e18;           // 1 trillion USD (scaled by 1e6)
    
    // Contract deployment timestamp
    uint64 public immutable deploymentTimestamp;
    
    // Token contracts
    IERC20 public constant JBM_TOKEN = IERC20(0x3313338Fe4bB2A166B81483bfCb2d4A6A1ebBa8D);
    IERC20 public constant USDC_TOKEN = IERC20(0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913); // Base USDC
    uint256 public constant JBM_RETRY_COST = 1e18; // 1 JBM token
    
    // Events (optimized with fewer indexed parameters to save gas)
    event AccountCreated(address indexed user, uint256 indexed fid, uint64 timestamp);
    event Subscribed(address indexed user, uint256 indexed fid, uint64 expiresAt);
    event SessionStarted(address indexed user, uint256 indexed fid, uint64 startTime, uint64 expiresAt);
    event SignalCreated(uint256 indexed signalId, uint256 indexed fid, uint64 expiresAt);
    event SignalSettled(uint256 indexed signalId, uint256 indexed fid, Status status, uint8 correctPredictions);
    
    // Errors
    error InvalidFid();
    error InvalidMarketCap();
    error InvalidDirection();
    error AccountNotFound();
    error UserBanned();
    error AlreadySignaledToday();
    error AccountAlreadyExists();
    error FidAlreadyRegistered();
    error SessionNotActive();
    error SessionAlreadyActive();
    error SessionExpiredError();
    error NoRetryAvailable();
    error InsufficientJBM();
    error InsufficientUSDC();
    error JBMTransferFailed();
    error USDCTransferFailed();
    error SignalNotFound();
    error SignalNotActive();
    error InvalidTokenAddress();
    
    constructor() Ownable(msg.sender) {
        deploymentTimestamp = uint64(block.timestamp);
    }
    
    /**
     * @notice Create account (gas-optimized, no username/pfp to save gas)
     */
    function createAccount(uint256 fid) external {
        if (fid == 0) revert InvalidFid();
        if (accounts[msg.sender].fid != 0) revert AccountAlreadyExists();
        if (fidToAddress[fid] != address(0)) revert FidAlreadyRegistered();
        
        accounts[msg.sender] = Account({
            fid: fid,
            createdAt: uint64(block.timestamp),
            isBanned: false,
            isSubscriber: false
        });
        
        fidToAddress[fid] = msg.sender;
        totalAccounts++;
        
        emit AccountCreated(msg.sender, fid, uint64(block.timestamp));
    }
    
    /**
     * @notice Subscribe for unlimited access (8 USDC for 30 days)
     */
    function subscribe() external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        // Check USDC balance and transfer
        if (USDC_TOKEN.balanceOf(msg.sender) < SUBSCRIPTION_PRICE) revert InsufficientUSDC();
        if (!USDC_TOKEN.transferFrom(msg.sender, address(this), SUBSCRIPTION_PRICE)) {
            revert USDCTransferFailed();
        }
        
        // Set subscription
        uint64 expiresAt = uint64(block.timestamp + SUBSCRIPTION_DURATION);
        subscriptionExpiry[msg.sender] = expiresAt;
        accounts[msg.sender].isSubscriber = true;
        
        emit Subscribed(msg.sender, accounts[msg.sender].fid, expiresAt);
    }
    
    /**
     * @notice Check if user is subscriber (public view function)
     */
    function isSubscriber(address user) external view returns (bool) {
        return accounts[user].isSubscriber && block.timestamp < subscriptionExpiry[user];
    }
    
    /**
     * @notice Load miniapp - start session (only for non-subscribers)
     */
    function loadMiniapp() external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        // Subscribers don't need sessions
        if (accounts[msg.sender].isSubscriber && block.timestamp < subscriptionExpiry[msg.sender]) {
            return; // Subscribers can signal anytime
        }
        
        uint32 currentDay = uint32((block.timestamp - deploymentTimestamp) / 1 days);
        
        // Reset daily tracking if new day
        if (lastSignalDay[msg.sender] != currentDay) {
            submittedSignalToday[msg.sender] = false;
            usedRetryToday[msg.sender] = false;
            lastSignalDay[msg.sender] = currentDay;
        }
        
        if (submittedSignalToday[msg.sender]) revert AlreadySignaledToday();
        
        // Check for active session
        if (currentSession.isActive && 
            block.timestamp < currentSession.startTime + SESSION_DURATION) {
            revert SessionAlreadyActive();
        }
        
        // Start new session
        currentSession = Session({
            user: msg.sender,
            fid: accounts[msg.sender].fid,
            startTime: uint64(block.timestamp),
            isActive: true,
            usedRetry: false
        });
        
        uint64 expiresAt = uint64(block.timestamp + SESSION_DURATION);
        emit SessionStarted(msg.sender, accounts[msg.sender].fid, uint64(block.timestamp), expiresAt);
    }
    
    /**
     * @notice Purchase retry with JBM (only for non-subscribers)
     */
    function purchaseRetry() external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        // Subscribers don't need retries
        if (accounts[msg.sender].isSubscriber && block.timestamp < subscriptionExpiry[msg.sender]) {
            return;
        }
        
        uint32 currentDay = uint32((block.timestamp - deploymentTimestamp) / 1 days);
        
        if (lastSignalDay[msg.sender] != currentDay) {
            submittedSignalToday[msg.sender] = false;
            usedRetryToday[msg.sender] = false;
            lastSignalDay[msg.sender] = currentDay;
        }
        
        if (submittedSignalToday[msg.sender]) revert AlreadySignaledToday();
        if (usedRetryToday[msg.sender]) revert NoRetryAvailable();
        
        // Transfer JBM
        if (JBM_TOKEN.balanceOf(msg.sender) < JBM_RETRY_COST) revert InsufficientJBM();
        if (!JBM_TOKEN.transferFrom(msg.sender, address(this), JBM_RETRY_COST)) {
            revert JBMTransferFailed();
        }
        
        usedRetryToday[msg.sender] = true;
        
        // Start retry session
        currentSession = Session({
            user: msg.sender,
            fid: accounts[msg.sender].fid,
            startTime: uint64(block.timestamp),
            isActive: true,
            usedRetry: true
        });
        
        uint64 expiresAt = uint64(block.timestamp + SESSION_DURATION);
        emit SessionStarted(msg.sender, accounts[msg.sender].fid, uint64(block.timestamp), expiresAt);
    }
    
    /**
     * @notice Submit signal (gas-optimized)
     * @param tokens Array of 8 token predictions with ca, direction (0/1), and market cap
     */
    function submitSignal(TokenPrediction[8] calldata tokens) external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        bool isUserSubscriber = accounts[msg.sender].isSubscriber && 
                               block.timestamp < subscriptionExpiry[msg.sender];
        
        if (!isUserSubscriber) {
            // Non-subscribers need active session
            if (!currentSession.isActive || currentSession.user != msg.sender) {
                revert SessionNotActive();
            }
            
            if (block.timestamp >= currentSession.startTime + SESSION_DURATION) {
                revert SessionExpiredError();
            }
            
            uint32 currentDay = uint32((block.timestamp - deploymentTimestamp) / 1 days);
            
            if (lastSignalDay[msg.sender] != currentDay) {
                submittedSignalToday[msg.sender] = false;
                usedRetryToday[msg.sender] = false;
                lastSignalDay[msg.sender] = currentDay;
            }
            
            if (submittedSignalToday[msg.sender]) revert AlreadySignaledToday();
        }
        
        // Validate tokens (gas-optimized)
        for (uint256 i = 0; i < 8; i++) {
            if (tokens[i].ca == address(0)) revert InvalidTokenAddress();
            if (tokens[i].mc == 0 || tokens[i].mc > uint64(MAX_MARKET_CAP / 1e6)) revert InvalidMarketCap();
            if (tokens[i].direction > 1) revert InvalidDirection();
        }
        
        uint64 currentTime = uint64(block.timestamp);
        uint64 expiresAt = currentTime + 24 hours;
        
        // Create signal
        signals[nextSignalId] = Signal({
            fid: accounts[msg.sender].fid,
            tokens: tokens,
            createdAt: currentTime,
            expiresAt: expiresAt,
            status: Status.ACTIVE,
            correctPredictions: 0
        });
        
        userSignals[accounts[msg.sender].fid].push(nextSignalId);
        
        if (!isUserSubscriber) {
            submittedSignalToday[msg.sender] = true;
            currentSession.isActive = false; // End session
        }
        
        totalSignals++;
        
        emit SignalCreated(nextSignalId, accounts[msg.sender].fid, expiresAt);
        nextSignalId++;
    }
    
    /**
     * @notice Settle signal (gas-optimized)
     */
    function settleSignal(uint256 signalId, uint64[8] calldata exitMarketCaps) external onlyOwner {
        Signal storage signal = signals[signalId];
        
        if (signal.fid == 0) revert SignalNotFound();
        if (signal.status != Status.ACTIVE) revert SignalNotActive();
        
        uint64 currentTime = uint64(block.timestamp);
        Status newStatus;
        uint8 correctPredictions = 0;
        
        if (currentTime >= signal.expiresAt) {
            // Calculate score
            for (uint256 i = 0; i < 8; i++) {
                if (exitMarketCaps[i] == 0) revert InvalidMarketCap();
                
                bool marketCapWentUp = exitMarketCaps[i] > signal.tokens[i].mc;
                bool predictionCorrect = (signal.tokens[i].direction == UP && marketCapWentUp) ||
                                       (signal.tokens[i].direction == DOWN && !marketCapWentUp);
                
                if (predictionCorrect) {
                    correctPredictions++;
                }
            }
            
            signal.correctPredictions = correctPredictions;
            newStatus = correctPredictions > 4 ? Status.WON : Status.LOST;
        } else {
            newStatus = Status.EXPIRED;
        }
        
        signal.status = newStatus;
        emit SignalSettled(signalId, signal.fid, newStatus, correctPredictions);
    }
    
    /**
     * @notice Admin functions
     */
    function banAccount(address user) external onlyOwner {
        if (accounts[user].fid == 0) revert AccountNotFound();
        accounts[user].isBanned = true;
    }
    
    function withdrawUSDC(uint256 amount) external onlyOwner {
        if (!USDC_TOKEN.transfer(msg.sender, amount)) revert USDCTransferFailed();
    }
    
    function withdrawJBM(uint256 amount) external onlyOwner {
        if (!JBM_TOKEN.transfer(msg.sender, amount)) revert JBMTransferFailed();
    }
    
    // ========================================================================================
    // VIEW FUNCTIONS (gas-optimized)
    // ========================================================================================
    
    function getAccount(address user) external view returns (Account memory) {
        return accounts[user];
    }
    
    function getSignal(uint256 signalId) external view returns (Signal memory) {
        return signals[signalId];
    }
    
    function getUserSignals(uint256 fid) external view returns (uint256[] memory) {
        return userSignals[fid];
    }
    
    function getUserDailyStatus() external view returns (
        bool hasSignaledToday,
        bool hasUsedRetry,
        bool canSignal,
        bool canRetry,
        bool isUserSubscriber
    ) {
        isUserSubscriber = accounts[msg.sender].isSubscriber && 
                          block.timestamp < subscriptionExpiry[msg.sender];
        
        if (isUserSubscriber) {
            return (false, false, true, false, true); // Subscribers can always signal
        }
        
        uint32 currentDay = uint32((block.timestamp - deploymentTimestamp) / 1 days);
        
        if (lastSignalDay[msg.sender] != currentDay) {
            return (false, false, true, true, false);
        }
        
        hasSignaledToday = submittedSignalToday[msg.sender];
        hasUsedRetry = usedRetryToday[msg.sender];
        canSignal = !hasSignaledToday;
        canRetry = !hasSignaledToday && !hasUsedRetry;
        
        return (hasSignaledToday, hasUsedRetry, canSignal, canRetry, false);
    }
    
    function getContractStats() external view returns (
        uint256 _totalSignals,
        uint256 _totalAccounts,
        uint256 _deploymentTimestamp,
        uint256 _usdcBalance,
        uint256 _jbmBalance
    ) {
        return (
            totalSignals,
            totalAccounts,
            deploymentTimestamp,
            USDC_TOKEN.balanceOf(address(this)),
            JBM_TOKEN.balanceOf(address(this))
        );
    }
}