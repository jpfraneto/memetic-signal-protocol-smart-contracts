// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title Project Lighthouse V11 - Daily Signal Protocol
 * @notice Simplified daily prediction system with 88-second session windows
 * @dev Clean implementation focused on daily 8-token signals with JBM retry mechanism
 * 
 * ============================================================================
 *                              SYSTEM OVERVIEW
 * ============================================================================
 * 
 * This is a daily prediction protocol where users signal on 8 cryptocurrency tokens.
 * 
 * CORE MECHANICS:
 * - Users create accounts with Farcaster ID, profile picture, and username
 * - Each day, users get one free 88-second session to submit a signal
 * - A signal contains predictions for 8 tokens (UP/DOWN with market cap data)
 * - Users can set default 8 tokens stored on-chain for consistency
 * - If they miss their session, they can pay 1 JBM token for a retry
 * - Maximum 2 attempts per day (1 free + 1 paid retry)
 * 
 * SESSION FLOW:
 * 1. User calls loadMiniapp() to start 88-second session
 * 2. Backend receives event and fetches market data for user's tokens
 * 3. User submits signal within 88 seconds or session expires
 * 4. If missed, user can pay 1 JBM token for one more attempt
 * 
 * DAILY RHYTHM:
 * - Days calculated from contract deployment timestamp
 * - Each day starts at deploymentTimestamp + (n * 24 hours)
 * - Daily limits reset at day boundaries
 * 
 * TODO/FUTURE FEATURES (commented for future implementation):
 * - prizeInUSDC mechanism: Users could stake USDC on each token prediction
 * - Prize pools distributed based on correct predictions
 * - Economic incentives for accurate signaling
 * 
 * ============================================================================
 */
contract ProjectLighthouseV11 is Ownable {
    
    enum Direction { UP, DOWN }
    enum Status { ACTIVE, WON, LOST, EXPIRED }
    
    /**
     * @notice User account structure
     */
    struct Account {
        uint256 fid;
        string pfpUrl;
        string username;
        bool isBanned;
        uint256 createdAt;
    }
    
    /**
     * @notice Default token for user's preset list
     */
    struct DefaultToken {
        address ca;          // Contract address
        string ticker;       // Token symbol
    }
    
    /**
     * @notice Individual token prediction within a signal
     */
    struct TokenPrediction {
        address ca;              // Contract address
        uint256 mc;              // Market cap at signal time (scaled by 1e18)
        string ticker;           // Token symbol
        string tokenImageUrl;    // Token image URL
        uint256 prizeInUSDC;     // Prize amount (TODO: implement staking mechanism)
        Direction direction;     // UP or DOWN prediction
    }
    
    /**
     * @notice Daily signal containing 8 token predictions
     */
    struct Signal {
        uint256 fid;
        TokenPrediction[8] tokens;
        uint256 createdAt;
        uint256 expiresAt;
        Status status;
        uint8 correctPredictions;    // Number of correct predictions (0-8)
    }
    
    /**
     * @notice Session structure for 88-second window
     */
    struct Session {
        address user;
        uint256 fid;
        uint256 startTime;
        bool isActive;
        bool usedRetry;          // Whether user used their JBM retry for today
    }
    
    // Core storage
    mapping(address => Account) public accounts;
    mapping(uint256 => address) public fidToAddress;
    mapping(uint256 => Signal) public signals;
    mapping(uint256 => uint256[]) public userSignals;
    mapping(uint256 => DefaultToken[8]) public userDefaultTokens;
    
    // Daily tracking
    mapping(address => uint256) public lastSignalDay;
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
    
    // Contract deployment timestamp for day calculation
    uint256 public immutable deploymentTimestamp;
    
    // JBM token for retry mechanism
    IERC20 public constant JBM_TOKEN = IERC20(0x3313338Fe4bB2A166B81483bfCb2d4A6A1ebBa8D);
    uint256 public constant JBM_RETRY_COST = 1e18; // 1 JBM token
    
    // Events
    event AccountCreated(
        address indexed user,
        uint256 indexed fid,
        string pfpUrl,
        string username,
        uint256 timestamp
    );
    
    event AccountBanned(
        address indexed user,
        uint256 indexed fid,
        uint256 timestamp
    );
    
    event DefaultTokensUpdated(
        address indexed user,
        uint256 indexed fid,
        DefaultToken[8] defaultTokens,
        uint256 timestamp
    );
    
    event SessionStarted(
        address indexed user,
        uint256 indexed fid,
        DefaultToken[8] defaultTokens,
        bool isRetry,
        uint256 startTime,
        uint256 expiresAt
    );
    
    event SessionExpired(
        address indexed user,
        uint256 indexed fid,
        uint256 timestamp
    );
    
    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        TokenPrediction[8] tokens,
        uint256 expiresAt,
        uint256 timestamp
    );
    
    event SignalSettled(
        uint256 indexed signalId,
        uint256 indexed fid,
        Status status,
        uint8 correctPredictions,
        uint256 timestamp
    );
    
    event RetryPurchased(
        address indexed user,
        uint256 indexed fid,
        uint256 jbmPaid,
        uint256 timestamp
    );
    
    // Errors
    error InvalidFid();
    error InvalidUsername();
    error InvalidMarketCap();
    error InvalidTokenAddress();
    error InvalidTicker();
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
    error JBMTransferFailed();
    error SignalNotFound();
    error SignalNotActive();
    error InvalidTokenCount();
    error InvalidExitMarketCapsLength();
    
    constructor() Ownable(msg.sender) {
        deploymentTimestamp = block.timestamp;
    }
    
    /**
     * @notice Create a new user account
     * @param fid Farcaster ID
     * @param pfpUrl Profile picture URL
     * @param username Username (max 20 characters)
     */
    function createAccount(
        uint256 fid,
        string calldata pfpUrl,
        string calldata username
    ) external {
        if (fid == 0) revert InvalidFid();
        if (bytes(username).length == 0 || bytes(username).length > MAX_USERNAME_LENGTH) revert InvalidUsername();
        if (accounts[msg.sender].fid != 0) revert AccountAlreadyExists();
        if (fidToAddress[fid] != address(0)) revert FidAlreadyRegistered();
        
        accounts[msg.sender] = Account({
            fid: fid,
            pfpUrl: pfpUrl,
            username: username,
            isBanned: false,
            createdAt: block.timestamp
        });
        
        // Store the bidirectional mapping
        fidToAddress[fid] = msg.sender;
        
        totalAccounts++;
        
        emit AccountCreated(msg.sender, fid, pfpUrl, username, block.timestamp);
    }
    
    /**
     * @notice Ban a user account (owner only)
     * @param user Address of user to ban
     */
    function banAccount(address user) external onlyOwner {
        if (accounts[user].fid == 0) revert AccountNotFound();
        
        accounts[user].isBanned = true;
        
        emit AccountBanned(user, accounts[user].fid, block.timestamp);
    }
    
    /**
     * @notice Set user's default 8 tokens
     * @param defaultTokens Array of 8 default tokens
     */
    function setDefaultTokens(DefaultToken[8] calldata defaultTokens) external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        // Validate tokens
        for (uint256 i = 0; i < 8; i++) {
            if (defaultTokens[i].ca == address(0)) revert InvalidTokenAddress();
            if (bytes(defaultTokens[i].ticker).length == 0) revert InvalidTicker();
        }
        
        // Store default tokens
        for (uint256 i = 0; i < 8; i++) {
            userDefaultTokens[accounts[msg.sender].fid][i] = defaultTokens[i];
        }
        
        emit DefaultTokensUpdated(
            msg.sender,
            accounts[msg.sender].fid,
            defaultTokens,
            block.timestamp
        );
    }
    
    /**
     * @notice Load miniapp and start 88-second session
     */
    function loadMiniapp() external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        uint256 currentDay = (block.timestamp - deploymentTimestamp) / 1 days;
        
        // Reset daily tracking if new day
        if (lastSignalDay[msg.sender] != currentDay) {
            submittedSignalToday[msg.sender] = false;
            usedRetryToday[msg.sender] = false;
            lastSignalDay[msg.sender] = currentDay;
        }
        
        // Check if user already signaled today
        if (submittedSignalToday[msg.sender]) revert AlreadySignaledToday();
        
        // Check if there's an active session and if it has expired
        if (currentSession.isActive && 
            block.timestamp < currentSession.startTime + SESSION_DURATION) {
            revert SessionAlreadyActive();
        }
        
        // End previous session if it exists and is expired
        if (currentSession.isActive) {
            emit SessionExpired(
                currentSession.user,
                currentSession.fid,
                block.timestamp
            );
        }
        
        // Start new session
        currentSession = Session({
            user: msg.sender,
            fid: accounts[msg.sender].fid,
            startTime: block.timestamp,
            isActive: true,
            usedRetry: false
        });
        
        uint256 expiresAt = block.timestamp + SESSION_DURATION;
        
        emit SessionStarted(
            msg.sender,
            accounts[msg.sender].fid,
            userDefaultTokens[accounts[msg.sender].fid],
            false, // Not a retry
            block.timestamp,
            expiresAt
        );
    }
    
    /**
     * @notice Purchase retry with JBM token and start new session
     */
    function purchaseRetry() external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        uint256 currentDay = (block.timestamp - deploymentTimestamp) / 1 days;
        
        // Reset daily tracking if new day
        if (lastSignalDay[msg.sender] != currentDay) {
            submittedSignalToday[msg.sender] = false;
            usedRetryToday[msg.sender] = false;
            lastSignalDay[msg.sender] = currentDay;
        }
        
        // Check if user already signaled today or already used retry
        if (submittedSignalToday[msg.sender]) revert AlreadySignaledToday();
        if (usedRetryToday[msg.sender]) revert NoRetryAvailable();
        
        // Check JBM balance and transfer
        if (JBM_TOKEN.balanceOf(msg.sender) < JBM_RETRY_COST) revert InsufficientJBM();
        if (!JBM_TOKEN.transferFrom(msg.sender, address(this), JBM_RETRY_COST)) {
            revert JBMTransferFailed();
        }
        
        // Mark retry as used
        usedRetryToday[msg.sender] = true;
        
        // Check if there's an active session and end it
        if (currentSession.isActive) {
            emit SessionExpired(
                currentSession.user,
                currentSession.fid,
                block.timestamp
            );
        }
        
        // Start retry session
        currentSession = Session({
            user: msg.sender,
            fid: accounts[msg.sender].fid,
            startTime: block.timestamp,
            isActive: true,
            usedRetry: true
        });
        
        uint256 expiresAt = block.timestamp + SESSION_DURATION;
        
        emit RetryPurchased(
            msg.sender,
            accounts[msg.sender].fid,
            JBM_RETRY_COST,
            block.timestamp
        );
        
        emit SessionStarted(
            msg.sender,
            accounts[msg.sender].fid,
            userDefaultTokens[accounts[msg.sender].fid],
            true, // Is a retry
            block.timestamp,
            expiresAt
        );
    }
    
    /**
     * @notice Submit daily signal with 8 token predictions
     * @param tokens Array of 8 token predictions
     */
    function submitSignal(TokenPrediction[8] calldata tokens) external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        // Check if user has active session
        if (!currentSession.isActive || currentSession.user != msg.sender) {
            revert SessionNotActive();
        }
        
        // Check if session has expired
        if (block.timestamp >= currentSession.startTime + SESSION_DURATION) {
            revert SessionExpiredError();
        }
        
        uint256 currentDay = (block.timestamp - deploymentTimestamp) / 1 days;
        
        // Reset daily tracking if new day
        if (lastSignalDay[msg.sender] != currentDay) {
            submittedSignalToday[msg.sender] = false;
            usedRetryToday[msg.sender] = false;
            lastSignalDay[msg.sender] = currentDay;
        }
        
        // Check if user already signaled today
        if (submittedSignalToday[msg.sender]) revert AlreadySignaledToday();
        
        // Validate token predictions
        for (uint256 i = 0; i < 8; i++) {
            if (tokens[i].ca == address(0)) revert InvalidTokenAddress();
            if (tokens[i].mc == 0) revert InvalidMarketCap();
            if (bytes(tokens[i].ticker).length == 0) revert InvalidTicker();
        }
        
        uint256 currentTime = block.timestamp;
        uint256 expiresAt = currentTime + 24 hours; // 24-hour prediction window
        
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
        submittedSignalToday[msg.sender] = true;
        totalSignals++;
        
        emit SignalCreated(
            nextSignalId,
            accounts[msg.sender].fid,
            tokens,
            expiresAt,
            currentTime
        );
        
        nextSignalId++;
        
        // End session after successful signal submission
        currentSession.isActive = false;
    }
    
    /**
     * @notice Settle a signal by comparing exit market caps with predictions
     * @param signalId ID of signal to settle
     * @param exitMarketCaps Array of 8 final market caps (scaled by 1e18)
     */
    function settleSignal(uint256 signalId, uint256[8] calldata exitMarketCaps) external onlyOwner {
        Signal storage signal = signals[signalId];
        
        if (signal.fid == 0) revert SignalNotFound();
        if (signal.status != Status.ACTIVE) revert SignalNotActive();
        
        // Validate exit market caps
        for (uint256 i = 0; i < 8; i++) {
            if (exitMarketCaps[i] == 0) revert InvalidMarketCap();
        }
        
        uint256 currentTime = block.timestamp;
        Status newStatus;
        uint8 correctPredictions = 0;
        
        if (currentTime >= signal.expiresAt) {
            // Signal expired, calculate correct predictions
            for (uint256 i = 0; i < 8; i++) {
                bool marketCapWentUp = exitMarketCaps[i] > signal.tokens[i].mc;
                bool predictionCorrect = (signal.tokens[i].direction == Direction.UP && marketCapWentUp) ||
                                       (signal.tokens[i].direction == Direction.DOWN && !marketCapWentUp);
                
                if (predictionCorrect) {
                    correctPredictions++;
                }
            }
            
            signal.correctPredictions = correctPredictions;
            // Win if more than half predictions are correct
            newStatus = correctPredictions > 4 ? Status.WON : Status.LOST;
        } else {
            // Signal settled early
            newStatus = Status.EXPIRED;
        }
        
        signal.status = newStatus;
        
        emit SignalSettled(signalId, signal.fid, newStatus, correctPredictions, currentTime);
    }
    
    /**
     * @notice Withdraw JBM tokens collected from retries (owner only)
     * @param amount Amount of JBM tokens to withdraw
     */
    function withdrawJBM(uint256 amount) external onlyOwner {
        if (!JBM_TOKEN.transfer(msg.sender, amount)) revert JBMTransferFailed();
    }
    
    // ========================================================================================
    // VIEW FUNCTIONS
    // ========================================================================================
    
    /**
     * @notice Get user account by address
     */
    function getAccount(address user) external view returns (Account memory) {
        return accounts[user];
    }
    
    /**
     * @notice Get user account by FID
     */
    function getAccountByFid(uint256 fid) external view returns (Account memory) {
        address user = fidToAddress[fid];
        if (user == address(0)) revert AccountNotFound();
        return accounts[user];
    }
    
    /**
     * @notice Get wallet address by FID
     */
    function getAddressByFid(uint256 fid) external view returns (address) {
        address user = fidToAddress[fid];
        if (user == address(0)) revert AccountNotFound();
        return user;
    }
    
    /**
     * @notice Get user's default tokens
     */
    function getUserDefaultTokens(uint256 fid) external view returns (DefaultToken[8] memory) {
        return userDefaultTokens[fid];
    }
    
    /**
     * @notice Get active session information
     */
    function getActiveSession() external view returns (Session memory) {
        // Check if session is still active (not expired)
        if (currentSession.isActive && 
            block.timestamp < currentSession.startTime + SESSION_DURATION) {
            return currentSession;
        }
        
        // Return empty session if expired or inactive
        return Session({
            user: address(0),
            fid: 0,
            startTime: 0,
            isActive: false,
            usedRetry: false
        });
    }
    
    /**
     * @notice Get time remaining in current session
     */
    function getSessionTimeRemaining() external view returns (uint256) {
        if (!currentSession.isActive) return 0;
        
        uint256 elapsed = block.timestamp - currentSession.startTime;
        if (elapsed >= SESSION_DURATION) return 0;
        
        return SESSION_DURATION - elapsed;
    }
    
    /**
     * @notice Check current user's daily status
     */
    function getUserDailyStatus() external view returns (
        bool hasSignaledToday,
        bool hasUsedRetry,
        bool canSignal,
        bool canRetry
    ) {
        uint256 currentDay = (block.timestamp - deploymentTimestamp) / 1 days;
        
        if (lastSignalDay[msg.sender] != currentDay) {
            // New day, reset everything
            return (false, false, true, true);
        }
        
        hasSignaledToday = submittedSignalToday[msg.sender];
        hasUsedRetry = usedRetryToday[msg.sender];
        canSignal = !hasSignaledToday;
        canRetry = !hasSignaledToday && !hasUsedRetry;
        
        return (hasSignaledToday, hasUsedRetry, canSignal, canRetry);
    }
    
    /**
     * @notice Get signal by ID
     */
    function getSignal(uint256 signalId) external view returns (Signal memory) {
        return signals[signalId];
    }
    
    /**
     * @notice Get user's signals
     */
    function getUserSignals(uint256 fid) external view returns (uint256[] memory) {
        return userSignals[fid];
    }
    
    /**
     * @notice Get user's active signals
     */
    function getUserActiveSignals(uint256 fid) external view returns (Signal[] memory) {
        uint256[] memory userSignalIds = userSignals[fid];
        
        // Count active signals first
        uint256 activeCount = 0;
        for (uint256 i = 0; i < userSignalIds.length; i++) {
            if (signals[userSignalIds[i]].status == Status.ACTIVE) {
                activeCount++;
            }
        }
        
        // Build active signals array
        Signal[] memory activeSignals = new Signal[](activeCount);
        uint256 index = 0;
        for (uint256 i = 0; i < userSignalIds.length; i++) {
            Signal memory signal = signals[userSignalIds[i]];
            if (signal.status == Status.ACTIVE) {
                activeSignals[index] = signal;
                index++;
            }
        }
        
        return activeSignals;
    }
    
    /**
     * @notice Get recent signals
     */
    function getRecentSignals(uint256 limit) external view returns (Signal[] memory) {
        uint256 totalExisting = nextSignalId - 1;
        uint256 count = limit > totalExisting ? totalExisting : limit;
        
        Signal[] memory result = new Signal[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = signals[totalExisting - i];
        }
        
        return result;
    }
    
    /**
     * @notice Get current day number since deployment
     */
    function getCurrentDay() external view returns (uint256) {
        return (block.timestamp - deploymentTimestamp) / 1 days;
    }
    
    /**
     * @notice Get contract statistics
     */
    function getContractStats() external view returns (
        uint256 _totalSignals,
        uint256 _totalAccounts,
        uint256 _deploymentTimestamp,
        uint256 _jbmBalance
    ) {
        return (
            totalSignals, 
            totalAccounts, 
            deploymentTimestamp,
            JBM_TOKEN.balanceOf(address(this))
        );
    }
    
    /**
     * @notice Check user's JBM balance
     */
    function getUserJBMBalance(address user) external view returns (uint256) {
        return JBM_TOKEN.balanceOf(user);
    }
}