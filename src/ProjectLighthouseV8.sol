// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title Project Lighthouse V8 - Ultra Simple Signal Protocol
 * @notice Minimal system for recording market cap predictions
 * @dev Simple account system with 24-hour predictions and daily limits
 */
contract ProjectLighthouseV8 is Ownable {
    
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
     * @notice Signal structure - simplified prediction
     */
    struct Signal {
        uint256 fid;
        Direction direction;
        uint256 entryMarketCap;
        uint256 createdAt;
        uint256 expiresAt;
        Status status;
    }
    
    // Storage
    mapping(address => Account) public accounts;
    mapping(uint256 => address) public fidToAddress;
    mapping(uint256 => Signal) public signals;
    mapping(uint256 => uint256[]) public userSignals;
    mapping(address => uint256) public dailySignalCount;
    mapping(address => uint256) public lastSignalDay;
    
    // Counters
    uint256 public nextSignalId = 1;
    uint256 public totalSignals;
    uint256 public totalAccounts;
    
    // Constants
    uint256 public constant SIGNALS_PER_DAY = 3;
    uint256 public constant SIGNAL_DURATION = 24 hours;
    uint256 public constant MAX_USERNAME_LENGTH = 20;
    
    // Contract deployment timestamp for day calculation
    uint256 public immutable deploymentTimestamp;
    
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
    
    error InvalidFid();
    error InvalidUsername();
    error InvalidMarketCap();
    error AccountNotFound();
    error UserBanned();
    error DailyLimitExceeded();
    error SignalNotFound();
    error SignalNotActive();
    error AccountAlreadyExists();
    error FidAlreadyRegistered();
    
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
     * @notice Create a signal (prediction)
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
     * @notice Settle a signal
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
        uint256 _totalAccounts,
        uint256 _deploymentTimestamp
    ) {
        return (totalSignals, totalAccounts, deploymentTimestamp);
    }
}
