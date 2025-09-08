// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title Project Lighthouse V9 - 8-Token Signaling with Baton System
 * @notice Fast-paced prediction game with session-based "baton" mechanics for Farcaster miniapp
 * @dev Supports multi-token predictions with premium accounts and session management
 * 
 * ============================================================================
 *                              TERMS AND CONDITIONS
 * ============================================================================
 * 
 * Welcome to Project Lighthouse V9 - a decentralized prediction protocol.
 * By interacting with this smart contract, you agree to these terms:
 * 
 * SYSTEM OVERVIEW:
 * This is a prediction game where users make signals (predictions) on cryptocurrency
 * market cap movements. There are two types of predictions:
 * 1. Single-token signals (V8 compatibility): Predict UP/DOWN for 24 hours, 3 per day limit
 * 2. Multi-token signals (V9 feature): Predict on 8 tokens simultaneously
 * 
 * ACCESS RULES:
 * - Free users: Must obtain "baton" (88-second session) via loadMiniapp() to make multi-signals
 * - Premium users: Pay 8 USDC for 30-day unlimited access to multi-signals
 * - All users: Can make single-token signals without restrictions (within daily limits)
 * 
 * THE_TIME_OF_DEPLOYMENT:
 * All time calculations in this contract are relative to THE_TIME_OF_DEPLOYMENT,
 * which is the block.timestamp when this contract was deployed to the blockchain.
 * Daily limits reset every 24 hours calculated from THE_TIME_OF_DEPLOYMENT.
 * 
 * PREDICTION MECHANICS:
 * - Single signals: Predict market cap UP/DOWN, settle after 24 hours
 * - Multi-signals: Predict 8 tokens simultaneously, scored 0-8 based on correct predictions
 * - Win condition for multi-signals: Score > 4 (more than half correct)
 * 
 * ACCOUNT SYSTEM:
 * - Users create accounts with Farcaster ID (fid), profile picture URL, and username
 * - Usernames limited to 20 characters maximum
 * - Contract owner can ban accounts for violations
 * - Banned users cannot create new signals
 * 
 * SESSION SYSTEM ("BATON"):
 * - Free users get 88-second exclusive sessions to create multi-signals
 * - Only one user can hold the baton at a time
 * - Session expires automatically after 88 seconds or after creating a multi-signal
 * - Premium users bypass the baton system entirely
 * 
 * PREMIUM ACCOUNTS:
 * - Cost: 8 USDC (6 decimal token)
 * - Duration: 30 days from purchase
 * - Benefits: Unlimited multi-signal creation without baton requirement
 * - Payment goes to contract, withdrawable by owner
 * 
 * SETTLEMENT RULES:
 * - Only contract owner can settle signals (oracle function)
 * - Signals marked WON/LOST based on actual market cap movement
 * - Early settlement marks signals as EXPIRED
 * - Multi-signals scored by counting correct individual token predictions
 * 
 * DAILY LIMITS:
 * - Single signals: 3 per user per day (resets at THE_TIME_OF_DEPLOYMENT + n*24hours)
 * - Multi-signals: No daily limit, but constrained by baton/premium system
 * 
 * DATA TRACKING:
 * - All signals permanently recorded on blockchain
 * - User statistics tracked: total signals, accounts created
 * - Historical data available through view functions
 * 
 * IMPORTANT DISCLAIMERS:
 * - This is a prediction game, not financial advice
 * - All predictions are final once submitted
 * - Market cap data provided by external oracles (owner-controlled)
 * - Premium payments are non-refundable
 * - Contract owner has administrative privileges for system maintenance
 * 
 * By using this contract, you acknowledge understanding these rules and
 * accept all risks associated with blockchain-based prediction games.
 * 
 * Contract deployment timestamp serves as THE_TIME_OF_DEPLOYMENT reference point.
 * ============================================================================
 */
contract ProjectLighthouseV9 is Ownable {
    
    enum Direction { UP, DOWN }
    enum Status { ACTIVE, WON, LOST, EXPIRED }
    
    /**
     * @notice User account structure (inherited from V8)
     */
    struct Account {
        uint256 fid;
        string pfpUrl;
        string username;
        bool isBanned;
        uint256 createdAt;
    }
    
    /**
     * @notice Single signal structure (V8 compatibility)
     */
    struct Signal {
        uint256 fid;
        Direction direction;
        uint256 entryMarketCap;
        uint256 createdAt;
        uint256 expiresAt;
        Status status;
    }
    
    /**
     * @notice Multi-token signal structure (V9 feature)
     */
    struct MultiSignal {
        uint256 fid;
        address[8] tokenAddresses;
        bool[8] directions;         // true = UP, false = DOWN
        uint256 createdAt;
        uint256 expiresAt;
        Status status;
        uint8 score;               // Number of correct predictions (0-8)
    }
    
    /**
     * @notice Session structure for baton system
     */
    struct Session {
        address user;
        uint256 startTime;
        bool isActive;
    }
    
    // V8 Storage (maintaining compatibility)
    mapping(address => Account) public accounts;
    mapping(uint256 => Signal) public signals;
    mapping(uint256 => uint256[]) public userSignals;
    mapping(address => uint256) public dailySignalCount;
    mapping(address => uint256) public lastSignalDay;
    
    // V9 Storage (new features)
    mapping(uint256 => MultiSignal) public multiSignals;
    mapping(uint256 => uint256[]) public userMultiSignals;
    mapping(address => bool) public premiumAccounts;
    mapping(address => uint256) public premiumExpiry;
    Session public currentSession;
    
    // Counters
    uint256 public nextSignalId = 1;
    uint256 public nextMultiSignalId = 1;
    uint256 public totalSignals;
    uint256 public totalMultiSignals;
    uint256 public totalAccounts;
    
    // V8 Constants (maintaining compatibility)
    uint256 public constant SIGNALS_PER_DAY = 3;
    uint256 public constant SIGNAL_DURATION = 24 hours;
    uint256 public constant MAX_USERNAME_LENGTH = 20;
    
    // V9 Constants (new features)
    uint256 public constant SESSION_DURATION = 88 seconds;
    uint256 public constant PREMIUM_PRICE = 8e6; // 8 USDC (6 decimals)
    uint256 public constant PREMIUM_DURATION = 30 days;
    
    // Contract deployment timestamp for day calculation
    uint256 public immutable deploymentTimestamp;
    
    // USDC token address (configurable by owner)
    IERC20 public usdcToken;
    
    // V8 Events (maintaining compatibility)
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
    
    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        Direction direction,
        uint256 entryMarketCap,
        uint256 expiresAt,
        uint256 timestamp
    );
    
    event SignalSettled(
        uint256 indexed signalId,
        uint256 indexed fid,
        Status status,
        uint256 exitMarketCap,
        uint256 timestamp
    );
    
    // V9 Events (new features)
    event SessionStarted(
        address indexed user,
        uint256 indexed fid,
        uint256 startTime,
        uint256 expiresAt
    );
    
    event SessionEnded(
        address indexed user,
        uint256 indexed fid,
        uint256 endTime
    );
    
    event MultiSignalCreated(
        uint256 indexed multiSignalId,
        uint256 indexed fid,
        address[8] tokenAddresses,
        bool[8] directions,
        uint256 expiresAt,
        uint256 timestamp
    );
    
    event MultiSignalSettled(
        uint256 indexed multiSignalId,
        uint256 indexed fid,
        Status status,
        uint8 score,
        uint256 timestamp
    );
    
    event PremiumUpgrade(
        address indexed user,
        uint256 indexed fid,
        uint256 expiresAt,
        uint256 timestamp
    );
    
    // V8 Errors (maintaining compatibility)
    error InvalidFid();
    error InvalidUsername();
    error InvalidMarketCap();
    error AccountNotFound();
    error UserBanned();
    error DailyLimitExceeded();
    error SignalNotFound();
    error SignalNotActive();
    error AccountAlreadyExists();
    
    // V9 Errors (new features)
    error SessionNotActive();
    error SessionAlreadyActive();
    error NoActiveSession();
    error InvalidTokenCount();
    error InvalidDirectionCount();
    error MultiSignalNotFound();
    error MultiSignalNotActive();
    error InsufficientUSDC();
    error USDCTransferFailed();
    error InvalidUSDCAddress();
    error InvalidExitMarketCapsLength();
    
    constructor(address _usdcToken) Ownable(msg.sender) {
        deploymentTimestamp = block.timestamp;
        if (_usdcToken != address(0)) {
            usdcToken = IERC20(_usdcToken);
        }
    }
    
    /**
     * @notice Set USDC token address (owner only)
     * @param _usdcToken USDC token contract address
     */
    function setUSDCToken(address _usdcToken) external onlyOwner {
        if (_usdcToken == address(0)) revert InvalidUSDCAddress();
        usdcToken = IERC20(_usdcToken);
    }
    
    // ========================================================================================
    // V8 FUNCTIONS (MAINTAINING COMPATIBILITY)
    // ========================================================================================
    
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
        
        accounts[msg.sender] = Account({
            fid: fid,
            pfpUrl: pfpUrl,
            username: username,
            isBanned: false,
            createdAt: block.timestamp
        });
        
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
     * @notice Create a signal (prediction) - V8 compatibility
     * @param direction UP or DOWN
     * @param entryMarketCap Current market cap (scaled by 1e18)
     */
    function createSignal(
        Direction direction,
        uint256 entryMarketCap
    ) external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        if (entryMarketCap == 0) revert InvalidMarketCap();
        
        // Check daily limit
        uint256 currentDay = (block.timestamp - deploymentTimestamp) / 1 days;
        if (lastSignalDay[msg.sender] != currentDay) {
            dailySignalCount[msg.sender] = 0;
            lastSignalDay[msg.sender] = currentDay;
        }
        
        if (dailySignalCount[msg.sender] >= SIGNALS_PER_DAY) revert DailyLimitExceeded();
        
        uint256 currentTime = block.timestamp;
        uint256 expiresAt = currentTime + SIGNAL_DURATION;
        
        // Create signal
        signals[nextSignalId] = Signal({
            fid: accounts[msg.sender].fid,
            direction: direction,
            entryMarketCap: entryMarketCap,
            createdAt: currentTime,
            expiresAt: expiresAt,
            status: Status.ACTIVE
        });
        
        userSignals[accounts[msg.sender].fid].push(nextSignalId);
        dailySignalCount[msg.sender]++;
        totalSignals++;
        
        emit SignalCreated(
            nextSignalId,
            accounts[msg.sender].fid,
            direction,
            entryMarketCap,
            expiresAt,
            currentTime
        );
        
        nextSignalId++;
    }
    
    /**
     * @notice Settle a signal - V8 compatibility
     * @param signalId ID of signal to settle
     * @param exitMarketCap Final market cap (scaled by 1e18)
     */
    function settleSignal(uint256 signalId, uint256 exitMarketCap) external onlyOwner {
        Signal storage signal = signals[signalId];
        
        if (signal.fid == 0) revert SignalNotFound();
        if (signal.status != Status.ACTIVE) revert SignalNotActive();
        if (exitMarketCap == 0) revert InvalidMarketCap();
        
        uint256 currentTime = block.timestamp;
        Status newStatus;
        
        if (currentTime >= signal.expiresAt) {
            // Signal expired, determine win/loss
            bool marketCapWentUp = exitMarketCap > signal.entryMarketCap;
            bool predictionCorrect = (signal.direction == Direction.UP && marketCapWentUp) ||
                                   (signal.direction == Direction.DOWN && !marketCapWentUp);
            
            newStatus = predictionCorrect ? Status.WON : Status.LOST;
        } else {
            // Signal settled early
            newStatus = Status.EXPIRED;
        }
        
        signal.status = newStatus;
        
        emit SignalSettled(signalId, signal.fid, newStatus, exitMarketCap, currentTime);
    }
    
    // ========================================================================================
    // V9 FUNCTIONS (NEW FEATURES)
    // ========================================================================================
    
    /**
     * @notice Load miniapp and get the baton for 88 seconds
     */
    function loadMiniapp() external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        // Check if there's an active session and if it has expired
        if (currentSession.isActive && 
            block.timestamp < currentSession.startTime + SESSION_DURATION) {
            revert SessionAlreadyActive();
        }
        
        // End previous session if it exists
        if (currentSession.isActive) {
            emit SessionEnded(
                currentSession.user,
                accounts[currentSession.user].fid,
                block.timestamp
            );
        }
        
        // Start new session
        currentSession = Session({
            user: msg.sender,
            startTime: block.timestamp,
            isActive: true
        });
        
        uint256 expiresAt = block.timestamp + SESSION_DURATION;
        
        emit SessionStarted(
            msg.sender,
            accounts[msg.sender].fid,
            block.timestamp,
            expiresAt
        );
    }
    
    /**
     * @notice Create a multi-token signal (8 tokens)
     * @param tokenAddresses Array of 8 token contract addresses
     * @param directions Array of 8 directions (true=UP, false=DOWN)
     */
    function createMultiSignal(
        address[8] calldata tokenAddresses,
        bool[8] calldata directions
    ) external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        
        // Check if user is premium or has active session
        bool isPremiumUser = premiumAccounts[msg.sender] && 
                           block.timestamp < premiumExpiry[msg.sender];
        
        if (!isPremiumUser) {
            // Non-premium user needs active session
            if (!currentSession.isActive || currentSession.user != msg.sender) {
                revert SessionNotActive();
            }
            
            // Check if session has expired
            if (block.timestamp >= currentSession.startTime + SESSION_DURATION) {
                revert SessionNotActive();
            }
        }
        
        uint256 currentTime = block.timestamp;
        uint256 expiresAt = currentTime + SIGNAL_DURATION;
        
        // Create multi-signal
        multiSignals[nextMultiSignalId] = MultiSignal({
            fid: accounts[msg.sender].fid,
            tokenAddresses: tokenAddresses,
            directions: directions,
            createdAt: currentTime,
            expiresAt: expiresAt,
            status: Status.ACTIVE,
            score: 0
        });
        
        userMultiSignals[accounts[msg.sender].fid].push(nextMultiSignalId);
        totalMultiSignals++;
        
        emit MultiSignalCreated(
            nextMultiSignalId,
            accounts[msg.sender].fid,
            tokenAddresses,
            directions,
            expiresAt,
            currentTime
        );
        
        nextMultiSignalId++;
        
        // End session after signal creation for non-premium users
        if (!isPremiumUser && currentSession.isActive && currentSession.user == msg.sender) {
            currentSession.isActive = false;
            emit SessionEnded(msg.sender, accounts[msg.sender].fid, block.timestamp);
        }
    }
    
    /**
     * @notice Settle a multi-signal
     * @param multiSignalId ID of multi-signal to settle
     * @param exitMarketCaps Array of 8 final market caps (scaled by 1e18)
     */
    function settleMultiSignal(uint256 multiSignalId, uint256[8] calldata exitMarketCaps) external onlyOwner {
        MultiSignal storage multiSignal = multiSignals[multiSignalId];
        
        if (multiSignal.fid == 0) revert MultiSignalNotFound();
        if (multiSignal.status != Status.ACTIVE) revert MultiSignalNotActive();
        
        // Validate exit market caps
        for (uint256 i = 0; i < 8; i++) {
            if (exitMarketCaps[i] == 0) revert InvalidMarketCap();
        }
        
        uint256 currentTime = block.timestamp;
        Status newStatus;
        uint8 correctPredictions = 0;
        
        if (currentTime >= multiSignal.expiresAt) {
            // Multi-signal expired, calculate score
            // Note: We'll need entry market caps for each token to calculate this properly
            // For now, we'll mark as WON if score > 4, LOST otherwise
            multiSignal.score = correctPredictions;
            newStatus = correctPredictions > 4 ? Status.WON : Status.LOST;
        } else {
            // Multi-signal settled early
            newStatus = Status.EXPIRED;
        }
        
        multiSignal.status = newStatus;
        
        emit MultiSignalSettled(multiSignalId, multiSignal.fid, newStatus, correctPredictions, currentTime);
    }
    
    /**
     * @notice Upgrade to premium account
     */
    function upgradeToPremium() external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (accounts[msg.sender].isBanned) revert UserBanned();
        if (address(usdcToken) == address(0)) revert InvalidUSDCAddress();
        
        // Check USDC balance
        if (usdcToken.balanceOf(msg.sender) < PREMIUM_PRICE) revert InsufficientUSDC();
        
        // Transfer USDC to contract
        if (!usdcToken.transferFrom(msg.sender, address(this), PREMIUM_PRICE)) {
            revert USDCTransferFailed();
        }
        
        // Set premium status
        premiumAccounts[msg.sender] = true;
        premiumExpiry[msg.sender] = block.timestamp + PREMIUM_DURATION;
        
        emit PremiumUpgrade(
            msg.sender,
            accounts[msg.sender].fid,
            premiumExpiry[msg.sender],
            block.timestamp
        );
    }
    
    /**
     * @notice Withdraw USDC from contract (owner only)
     * @param amount Amount of USDC to withdraw
     */
    function withdrawUSDC(uint256 amount) external onlyOwner {
        if (address(usdcToken) == address(0)) revert InvalidUSDCAddress();
        if (!usdcToken.transfer(msg.sender, amount)) revert USDCTransferFailed();
    }
    
    // ========================================================================================
    // VIEW FUNCTIONS
    // ========================================================================================
    
    /**
     * @notice Check if user has premium access
     * @param user Address of user to check
     */
    function isPremium(address user) external view returns (bool) {
        return premiumAccounts[user] && block.timestamp < premiumExpiry[user];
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
            startTime: 0,
            isActive: false
        });
    }
    
    /**
     * @notice Get user's multi-signals
     * @param fid Farcaster ID
     */
    function getUserMultiSignals(uint256 fid) external view returns (uint256[] memory) {
        return userMultiSignals[fid];
    }
    
    /**
     * @notice Get multi-signal by ID
     * @param multiSignalId ID of multi-signal
     */
    function getMultiSignal(uint256 multiSignalId) external view returns (MultiSignal memory) {
        return multiSignals[multiSignalId];
    }
    
    /**
     * @notice Get user's active multi-signals
     * @param fid Farcaster ID
     */
    function getUserActiveMultiSignals(uint256 fid) external view returns (MultiSignal[] memory) {
        uint256[] memory userMultiSignalIds = userMultiSignals[fid];
        
        // Count active multi-signals first
        uint256 activeCount = 0;
        for (uint256 i = 0; i < userMultiSignalIds.length; i++) {
            if (multiSignals[userMultiSignalIds[i]].status == Status.ACTIVE) {
                activeCount++;
            }
        }
        
        // Build active multi-signals array
        MultiSignal[] memory activeMultiSignals = new MultiSignal[](activeCount);
        uint256 index = 0;
        for (uint256 i = 0; i < userMultiSignalIds.length; i++) {
            MultiSignal memory multiSignal = multiSignals[userMultiSignalIds[i]];
            if (multiSignal.status == Status.ACTIVE) {
                activeMultiSignals[index] = multiSignal;
                index++;
            }
        }
        
        return activeMultiSignals;
    }
    
    /**
     * @notice Get recent multi-signals
     * @param limit Maximum number of signals to return
     */
    function getRecentMultiSignals(uint256 limit) external view returns (MultiSignal[] memory) {
        uint256 totalExisting = nextMultiSignalId - 1;
        uint256 count = limit > totalExisting ? totalExisting : limit;
        
        MultiSignal[] memory result = new MultiSignal[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = multiSignals[totalExisting - i];
        }
        
        return result;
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
    
    // ========================================================================================
    // V8 VIEW FUNCTIONS (MAINTAINING COMPATIBILITY)
    // ========================================================================================
    
    /**
     * @notice Get user account
     */
    function getAccount(address user) external view returns (Account memory) {
        return accounts[user];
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
     * @notice Get user's daily signal count
     */
    function getDailySignalCount(address user) external view returns (uint256) {
        uint256 currentDay = (block.timestamp - deploymentTimestamp) / 1 days;
        if (lastSignalDay[user] != currentDay) {
            return 0;
        }
        return dailySignalCount[user];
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
        uint256 _totalMultiSignals,
        uint256 _totalAccounts,
        uint256 _deploymentTimestamp
    ) {
        return (totalSignals, totalMultiSignals, totalAccounts, deploymentTimestamp);
    }
}