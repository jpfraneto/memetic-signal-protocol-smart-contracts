// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title Project Lighthouse V14 - Enhanced Signal Protocol
 * @notice Updated version with deployment timestamp tracking and daily signal limits
 * @dev Core action: signal(ca, direction, timeframe) where:
 *      - ca: Ethereum contract address being predicted
 *      - direction: 0 (DOWN) or 1 (UP)
 *      - timeframe: 0-100 (maps to 24 hours - 30 days)
 *      - Anyone can signal with daily limits
 *      - Subscribers get unlimited daily signals
 */
contract ProjectLighthouseV14 is Ownable {
    
    // Core signal structure - minimal data
    struct Signal {
        uint256 fid;           // User's Farcaster ID
        address ca;            // Contract address being predicted
        uint8 direction;       // 0 = DOWN, 1 = UP
        uint8 timeframe;       // 0-100 (24h to 30d)
        uint64 createdAt;      // Creation timestamp
        uint64 expiresAt;      // Expiration timestamp
        bool isResolved;       // Resolution status
        bool won;              // Outcome (only valid if resolved)
    }
    
    // User account structure
    struct Account {
        uint256 fid;           // Farcaster ID
        bool isSubscribed;     // Subscription status
        uint64 subscriptionExpiry; // When subscription expires
    }
    
    // Storage
    mapping(address => Account) public accounts;
    mapping(uint256 => address) public fidToAddress;
    mapping(uint256 => Signal) public signals;
    mapping(uint256 => uint256[]) public userSignals; // fid => signalIds
    
    // Deployment timestamp (T0) - immutable for gas efficiency
    uint256 public immutable deploymentTimestamp;
    
    // Daily signal tracking (fid => day => count)
    mapping(uint256 => mapping(uint256 => uint256)) public dailySignalCount;
    
    // Counters
    uint256 public nextSignalId = 1;
    uint256 public totalSignals;
    uint256 public totalAccounts;
    
    // Constants
    uint256 public constant SUBSCRIPTION_PRICE = 8e6; // 8 USDC (6 decimals)
    uint256 public constant SUBSCRIPTION_DURATION = 30 days;
    uint256 public constant MIN_TIMEFRAME_HOURS = 24; // timeframe 0 = 24 hours
    uint256 public constant MAX_TIMEFRAME_HOURS = 720; // timeframe 100 = 30 days (720 hours)
    uint256 public constant DAILY_SIGNAL_LIMIT = 3; // Non-subscribers can signal 3 times per day
    
    // USDC token
    IERC20 public constant USDC = IERC20(0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913); // Base USDC
    
    // Events
    event AccountCreated(address indexed user, uint256 indexed fid);
    event Subscribed(address indexed user, uint256 indexed fid, uint64 expiresAt);
    event SignalCreated(uint256 indexed signalId, uint256 indexed fid, address indexed ca, uint8 direction, uint8 timeframe, uint64 expiresAt, bool isSubscriber);
    event SignalResolved(uint256 indexed signalId, uint256 indexed fid, bool won);
    
    // Errors
    error InvalidFid();
    error InvalidDirection();
    error InvalidTimeframe();
    error InvalidCA();
    error AccountNotFound();
    error AccountAlreadyExists();
    error FidAlreadyRegistered();
    error DailySignalLimitExceeded();
    error SignalNotFound();
    error SignalNotExpired();
    error SignalAlreadyResolved();
    error InsufficientUSDC();
    error USDCTransferFailed();
    
    constructor() Ownable(msg.sender) {
        deploymentTimestamp = block.timestamp;
    }
    
    /**
     * @notice Create user account
     * @param fid Farcaster ID (must be unique)
     */
    function createAccount(uint256 fid) external {
        if (fid == 0) revert InvalidFid();
        if (accounts[msg.sender].fid != 0) revert AccountAlreadyExists();
        if (fidToAddress[fid] != address(0)) revert FidAlreadyRegistered();
        
        accounts[msg.sender] = Account({
            fid: fid,
            isSubscribed: false,
            subscriptionExpiry: 0
        });
        
        fidToAddress[fid] = msg.sender;
        totalAccounts++;
        
        emit AccountCreated(msg.sender, fid);
    }
    
    /**
     * @notice Subscribe for unlimited signals (8 USDC for 30 days)
     */
    function subscribe() external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        
        // Transfer USDC
        if (USDC.balanceOf(msg.sender) < SUBSCRIPTION_PRICE) revert InsufficientUSDC();
        if (!USDC.transferFrom(msg.sender, address(this), SUBSCRIPTION_PRICE)) {
            revert USDCTransferFailed();
        }
        
        // Set subscription
        uint64 expiresAt = uint64(block.timestamp + SUBSCRIPTION_DURATION);
        accounts[msg.sender].isSubscribed = true;
        accounts[msg.sender].subscriptionExpiry = expiresAt;
        
        emit Subscribed(msg.sender, accounts[msg.sender].fid, expiresAt);
    }
    
    /**
     * @notice Create a signal - THE CORE ACTION
     * @dev Anyone can signal, but non-subscribers are limited to 3 signals per day
     * @param ca Contract address being predicted
     * @param direction 0 (DOWN) or 1 (UP)
     * @param timeframe 0-100 (24 hours to 30 days)
     */
    function signal(address ca, uint8 direction, uint8 timeframe) external {
        if (accounts[msg.sender].fid == 0) revert AccountNotFound();
        if (ca == address(0)) revert InvalidCA();
        if (direction > 1) revert InvalidDirection();
        if (timeframe > 100) revert InvalidTimeframe();
        
        uint256 userFid = accounts[msg.sender].fid;
        
        // Check if user is subscribed (unlimited signals)
        bool isActiveSubscriber = accounts[msg.sender].isSubscribed && 
                                block.timestamp < accounts[msg.sender].subscriptionExpiry;
        
        // If not subscribed, check daily signal limit
        if (!isActiveSubscriber) {
            uint256 currentDay = getCurrentDay();
            if (dailySignalCount[userFid][currentDay] >= DAILY_SIGNAL_LIMIT) {
                revert DailySignalLimitExceeded();
            }
            // Increment daily signal count for non-subscribers
            dailySignalCount[userFid][currentDay]++;
        }
        
        // Calculate expiration time
        // timeframe 0 = 24 hours, timeframe 100 = 30 days (720 hours)
        // Linear interpolation: hours = 24 + (timeframe * (720-24) / 100)
        uint256 timeframeHours = MIN_TIMEFRAME_HOURS + (uint256(timeframe) * (MAX_TIMEFRAME_HOURS - MIN_TIMEFRAME_HOURS) / 100);
        uint64 expiresAt = uint64(block.timestamp + (timeframeHours * 1 hours));
        
        // Create signal
        signals[nextSignalId] = Signal({
            fid: accounts[msg.sender].fid,
            ca: ca,
            direction: direction,
            timeframe: timeframe,
            createdAt: uint64(block.timestamp),
            expiresAt: expiresAt,
            isResolved: false,
            won: false
        });
        
        userSignals[accounts[msg.sender].fid].push(nextSignalId);
        totalSignals++;
        
        emit SignalCreated(
            nextSignalId,
            accounts[msg.sender].fid,
            ca,
            direction,
            timeframe,
            expiresAt,
            isActiveSubscriber
        );
        
        nextSignalId++;
    }
    
    /**
     * @notice Resolve signal (owner only, after timeframe ends)
     * @param signalId Signal to resolve
     * @param won Whether the prediction was correct
     */
    function resolveSignal(uint256 signalId, bool won) external onlyOwner {
        Signal storage sig = signals[signalId];
        
        if (sig.fid == 0) revert SignalNotFound();
        if (block.timestamp < sig.expiresAt) revert SignalNotExpired();
        if (sig.isResolved) revert SignalAlreadyResolved();
        
        sig.isResolved = true;
        sig.won = won;
        
        emit SignalResolved(signalId, sig.fid, won);
    }
    
    /**
     * @notice Withdraw USDC collected from subscriptions (owner only)
     */
    function withdrawUSDC(uint256 amount) external onlyOwner {
        if (!USDC.transfer(msg.sender, amount)) revert USDCTransferFailed();
    }
    
    /**
     * @notice Get current day number based on T0 (deployment timestamp)
     * @return Day number (0 = first 24h after deployment, 1 = next 24h, etc.)
     */
    function getCurrentDay() public view returns (uint256) {
        return (block.timestamp - deploymentTimestamp) / 1 days;
    }
    
    // ========================================================================================
    // VIEW FUNCTIONS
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
    
    function isSubscribed(address user) external view returns (bool) {
        return accounts[user].isSubscribed && block.timestamp < accounts[user].subscriptionExpiry;
    }
    
    function getTimeframeHours(uint8 timeframe) external pure returns (uint256) {
        if (timeframe > 100) return 0;
        return MIN_TIMEFRAME_HOURS + (uint256(timeframe) * (MAX_TIMEFRAME_HOURS - MIN_TIMEFRAME_HOURS) / 100);
    }
    
    /**
     * @notice Get daily signal count for a user on a specific day
     * @param fid User's Farcaster ID
     * @param day Day number (from getCurrentDay())
     * @return Number of signals created on that day
     */
    function getDailySignalCount(uint256 fid, uint256 day) external view returns (uint256) {
        return dailySignalCount[fid][day];
    }
    
    /**
     * @notice Get current day signal count for a user
     * @param fid User's Farcaster ID
     * @return Number of signals created today
     */
    function getCurrentDaySignalCount(uint256 fid) external view returns (uint256) {
        return dailySignalCount[fid][getCurrentDay()];
    }
    
    /**
     * @notice Get remaining daily signals for a user
     * @param user User's address
     * @return Remaining signals (type(uint256).max for unlimited subscribers)
     */
    function getRemainingDailySignals(address user) external view returns (uint256) {
        if (accounts[user].fid == 0) return 0;
        
        // Subscribers have unlimited signals
        if (accounts[user].isSubscribed && block.timestamp < accounts[user].subscriptionExpiry) {
            return type(uint256).max; // Unlimited
        }
        
        // Non-subscribers have daily limit
        uint256 used = dailySignalCount[accounts[user].fid][getCurrentDay()];
        return used >= DAILY_SIGNAL_LIMIT ? 0 : DAILY_SIGNAL_LIMIT - used;
    }
    
    /**
     * @notice Get contract statistics including T0 and current day
     * @return _totalSignals Total signals created
     * @return _totalAccounts Total accounts registered
     * @return _usdcBalance USDC balance in contract
     * @return _deploymentTimestamp Contract deployment timestamp (T0)
     * @return _currentDay Current day number since deployment
     */
    function getContractStats() external view returns (
        uint256 _totalSignals,
        uint256 _totalAccounts,
        uint256 _usdcBalance,
        uint256 _deploymentTimestamp,
        uint256 _currentDay
    ) {
        return (
            totalSignals,
            totalAccounts,
            USDC.balanceOf(address(this)),
            deploymentTimestamp,
            getCurrentDay()
        );
    }
}