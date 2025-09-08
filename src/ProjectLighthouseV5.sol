// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title Project Lighthouse V5 - Market Cap Prediction Protocol
 * @notice A trustless system for recording and tracking cryptocurrency market cap predictions
 * @dev This contract serves as an immutable ledger for market cap "takes" - predictions about
 *      whether token market caps will go UP or DOWN within specific timeframes. The goal is to
 *      create accountability for crypto influencers and traders by permanently recording
 *      their market cap predictions on-chain, enabling the calculation of Memetic Footprint Scores (MFS)
 *      based on prediction accuracy over time.
 *      
 *      Core focus: Market Capitalization predictions
 *      - Simple UP/DOWN predictions for market cap movement
 *      - Timeframes: 1 day, 7 days, 30 days
 *      - Entry market cap recording for accurate tracking
 *      - Automatic settlement system
 *      - Enhanced user statistics tracking
 */
contract ProjectLighthouseV5 is Ownable {
    
    /**
     * @notice Prediction direction for token market cap movement
     */
    enum Direction { UP, DOWN }
    
    /**
     * @notice Prediction timeframe for evaluation
     */
    enum Timeframe { DAYS_1, DAYS_7, DAYS_30 }
    
    /**
     * @notice Take status for tracking lifecycle
     */
    enum Status { ACTIVE, WON, LOST, EXPIRED }
    
    /**
     * @notice Core data structure representing a single market cap prediction
     * @dev Simplified structure focused on market cap tracking
     * 
     * @param fid Farcaster ID - unique identifier from the Farcaster social protocol
     * @param token Contract address of the ERC-20 token being predicted
     * @param ticker Token ticker symbol (e.g., "BTC", "ETH")
     * @param direction User's prediction - UP (bullish) or DOWN (bearish)
     * @param timeframe How long the prediction is valid (1d, 7d, 30d)
     * @param entryMarketCap Token market cap when prediction was made (in USD, scaled by 1e18)
     * @param exitMarketCap Token market cap when prediction was settled (in USD, scaled by 1e18)
     * @param createdAt Block timestamp when the prediction was made
     * @param expiresAt Block timestamp when the prediction expires
     * @param settledAt Block timestamp when the prediction was resolved (0 if not settled)
     * @param status Current status of the prediction
     * @param pnlBasisPoints P&L in basis points (10000 = 100%, negative for losses)
     */
    struct Take {
        uint256 fid;
        address token;
        string ticker;
        Direction direction;
        Timeframe timeframe;
        uint256 entryMarketCap;
        uint256 exitMarketCap;
        uint256 createdAt;
        uint256 expiresAt;
        uint256 settledAt;
        Status status;
        int256 pnlBasisPoints;
    }
    
    /**
     * @notice User statistics for MFS calculation
     * @param totalTakes Total number of predictions made
     * @param settledTakes Number of resolved predictions  
     * @param wonTakes Number of winning predictions
     * @param totalPnlBasisPoints Cumulative P&L across all settled takes
     * @param lastTakeAt Timestamp of most recent prediction
     * @param mfsScore Cached Memetic Footprint Score (0-10000 basis points)
     * @param mfsLastUpdated When MFS was last calculated
     */
    struct UserStats {
        uint256 totalTakes;
        uint256 settledTakes;
        uint256 wonTakes;
        int256 totalPnlBasisPoints;
        uint256 lastTakeAt;
        uint256 mfsScore;
        uint256 mfsLastUpdated;
    }
    
    // Data storage mappings
    mapping(uint256 => Take) public takes;               // takeId => Take data
    mapping(uint256 => uint256[]) public userTakes;      // fid => array of takeIds
    mapping(address => uint256[]) public tokenTakes;     // token => array of takeIds
    mapping(uint256 => UserStats) public userStats;      // fid => user statistics
    
    // Global counters
    uint256 public nextTakeId = 1;
    uint256 public totalTakes;
    uint256 public totalActiveTakes;
    uint256 public totalSettledTakes;
    
    // Configuration
    mapping(Timeframe => uint256) public timeframeDurations;  // Timeframe => seconds
    uint256 public constant MFS_DECIMALS = 10000;  // MFS score precision (basis points)
    
    /**
     * @notice Emitted when a user creates a new market cap prediction
     */
    event TakeCreated(
        uint256 indexed takeId,
        uint256 indexed fid,
        address indexed token,
        string ticker,
        Direction direction,
        Timeframe timeframe,
        uint256 entryMarketCap,
        uint256 expiresAt,
        uint256 timestamp
    );
    
    /**
     * @notice Emitted when a take is resolved
     */
    event TakeSettled(
        uint256 indexed takeId,
        uint256 indexed fid,
        address indexed token,
        Status status,
        uint256 exitMarketCap,
        int256 pnlBasisPoints,
        uint256 settledAt
    );
    
    /**
     * @notice Emitted when user MFS score is updated
     */
    event MFSUpdated(
        uint256 indexed fid,
        uint256 newScore,
        uint256 totalTakes,
        uint256 wonTakes,
        uint256 timestamp
    );
    
    // Custom errors
    error InvalidFid();
    error InvalidToken();
    error InvalidMarketCap();
    error InvalidTicker();
    error TakeNotFound();
    error TakeNotActive();
    error TakeNotExpired();
    error ArrayLengthMismatch();
    error InvalidTimeframe();
    
    /**
     * @notice Initialize the contract with timeframe durations
     */
    constructor() Ownable(msg.sender) {
        // Set timeframe durations in seconds
        timeframeDurations[Timeframe.DAYS_1] = 1 days;
        timeframeDurations[Timeframe.DAYS_7] = 7 days;
        timeframeDurations[Timeframe.DAYS_30] = 30 days;
    }
    
    /**
     * @notice Create a new market cap prediction
     * @param fid Farcaster ID of the user making the prediction
     * @param token Contract address of the token being predicted
     * @param ticker Token ticker symbol (e.g., "BTC", "ETH")
     * @param direction Prediction direction (UP or DOWN)
     * @param timeframe How long the prediction is valid
     * @param entryMarketCap Current token market cap when making prediction (in USD, scaled by 1e18)
     */
    function makeTake(
        uint256 fid,
        address token,
        string calldata ticker,
        Direction direction,
        Timeframe timeframe,
        uint256 entryMarketCap
    ) external {
        // Input validation
        if (fid == 0) revert InvalidFid();
        if (token == address(0)) revert InvalidToken();
        if (entryMarketCap == 0) revert InvalidMarketCap();
        if (bytes(ticker).length == 0) revert InvalidTicker();
        
        uint256 currentTime = block.timestamp;
        uint256 duration = timeframeDurations[timeframe];
        uint256 expiresAt = currentTime + duration;
        
        // Create take
        takes[nextTakeId] = Take({
            fid: fid,
            token: token,
            ticker: ticker,
            direction: direction,
            timeframe: timeframe,
            entryMarketCap: entryMarketCap,
            exitMarketCap: 0,
            createdAt: currentTime,
            expiresAt: expiresAt,
            settledAt: 0,
            status: Status.ACTIVE,
            pnlBasisPoints: 0
        });
        
        // Update mappings
        userTakes[fid].push(nextTakeId);
        tokenTakes[token].push(nextTakeId);
        
        // Update user stats
        UserStats storage stats = userStats[fid];
        stats.totalTakes++;
        stats.lastTakeAt = currentTime;
        
        // Update global counters
        totalTakes++;
        totalActiveTakes++;
        
        emit TakeCreated(
            nextTakeId,
            fid,
            token,
            ticker,
            direction,
            timeframe,
            entryMarketCap,
            expiresAt,
            currentTime
        );
        
        nextTakeId++;
    }
    
    /**
     * @notice Settle a take with final market cap and calculate outcome
     * @param takeId The take to settle
     * @param exitMarketCap Final token market cap for settlement (in USD, scaled by 1e18)
     */
    function settleTake(uint256 takeId, uint256 exitMarketCap) external onlyOwner {
        Take storage take = takes[takeId];
        
        if (take.fid == 0) revert TakeNotFound();
        if (take.status != Status.ACTIVE) revert TakeNotActive();
        if (exitMarketCap == 0) revert InvalidMarketCap();
        
        uint256 currentTime = block.timestamp;
        
        // Determine outcome based on direction and market cap movement
        Status newStatus;
        int256 pnlBasisPoints;
        
        if (currentTime >= take.expiresAt) {
            // Take expired, calculate win/loss
            bool marketCapWentUp = exitMarketCap > take.entryMarketCap;
            bool predictionCorrect = (take.direction == Direction.UP && marketCapWentUp) ||
                                   (take.direction == Direction.DOWN && !marketCapWentUp);
            
            newStatus = predictionCorrect ? Status.WON : Status.LOST;
            
            // Calculate P&L in basis points
            if (take.direction == Direction.UP) {
                pnlBasisPoints = int256(((exitMarketCap - take.entryMarketCap) * 10000) / take.entryMarketCap);
            } else {
                pnlBasisPoints = int256(((take.entryMarketCap - exitMarketCap) * 10000) / take.entryMarketCap);
            }
        } else {
            // Take settled early - mark as expired
            newStatus = Status.EXPIRED;
            pnlBasisPoints = 0;
        }
        
        // Update take
        take.exitMarketCap = exitMarketCap;
        take.settledAt = currentTime;
        take.status = newStatus;
        take.pnlBasisPoints = pnlBasisPoints;
        
        // Update user stats
        UserStats storage stats = userStats[take.fid];
        stats.settledTakes++;
        
        if (newStatus == Status.WON) {
            stats.wonTakes++;
        }
        
        if (newStatus != Status.EXPIRED) {
            stats.totalPnlBasisPoints += pnlBasisPoints;
        }
        
        // Update global counters
        totalActiveTakes--;
        totalSettledTakes++;
        
        emit TakeSettled(
            takeId,
            take.fid,
            take.token,
            newStatus,
            exitMarketCap,
            pnlBasisPoints,
            currentTime
        );
        
        // Update user's MFS score
        _updateMFS(take.fid);
    }
    
    /**
     * @notice Batch settle multiple takes efficiently
     */
    function batchSettleTakes(
        uint256[] calldata takeIds,
        uint256[] calldata exitMarketCaps
    ) external onlyOwner {
        if (takeIds.length != exitMarketCaps.length) revert ArrayLengthMismatch();
        
        for (uint256 i = 0; i < takeIds.length; i++) {
            // Use internal function to avoid repeated validations
            _settleTakeInternal(takeIds[i], exitMarketCaps[i]);
        }
    }
    
    /**
     * @notice Update timeframe duration (owner only)
     */
    function setTimeframeDuration(Timeframe timeframe, uint256 duration) external onlyOwner {
        timeframeDurations[timeframe] = duration;
    }
    
    /**
     * @notice Calculate and update Memetic Footprint Score for a user
     * @param fid User's Farcaster ID
     */
    function updateMFS(uint256 fid) external {
        _updateMFS(fid);
    }
    
    /**
     * @notice Internal function to calculate MFS based on performance metrics
     * @dev MFS = (winRate * 40% + consistency * 30% + recentPerformance * 30%) * 10000
     */
    function _updateMFS(uint256 fid) internal {
        UserStats storage stats = userStats[fid];
        
        if (stats.settledTakes < 5) {
            // Need minimum 5 settled takes for meaningful MFS
            stats.mfsScore = 0;
            stats.mfsLastUpdated = block.timestamp;
            return;
        }
        
        // Base win rate (40% weight)
        uint256 winRate = (stats.wonTakes * 10000) / stats.settledTakes;
        
        // Consistency factor (30% weight) - based on total activity
        uint256 consistency = stats.settledTakes > 20 ? 10000 : (stats.settledTakes * 500);
        
        // Recent performance (30% weight) - exponential decay for older takes
        uint256 recentPerformance = _calculateRecentPerformance(fid);
        
        // Calculate weighted MFS
        uint256 mfsScore = (winRate * 40 + consistency * 30 + recentPerformance * 30) / 100;
        
        stats.mfsScore = mfsScore;
        stats.mfsLastUpdated = block.timestamp;
        
        emit MFSUpdated(fid, mfsScore, stats.totalTakes, stats.wonTakes, block.timestamp);
    }
    
    /**
     * @notice Calculate recent performance with time decay
     */
    function _calculateRecentPerformance(uint256 fid) internal view returns (uint256) {
        uint256[] memory userTakeIds = userTakes[fid];
        if (userTakeIds.length == 0) return 0;
        
        uint256 recentWins = 0;
        uint256 recentTotal = 0;
        
        // Look at last 10 takes or all takes if less than 10
        uint256 startIndex = userTakeIds.length > 10 ? userTakeIds.length - 10 : 0;
        
        for (uint256 i = startIndex; i < userTakeIds.length; i++) {
            Take memory take = takes[userTakeIds[i]];
            if (take.status == Status.WON || take.status == Status.LOST) {
                recentTotal++;
                if (take.status == Status.WON) {
                    recentWins++;
                }
            }
        }
        
        return recentTotal > 0 ? (recentWins * 10000) / recentTotal : 0;
    }
    
    /**
     * @notice Internal settle function for batch operations
     */
    function _settleTakeInternal(uint256 takeId, uint256 exitMarketCap) internal {
        Take storage take = takes[takeId];
        
        if (take.fid == 0 || take.status != Status.ACTIVE || exitMarketCap == 0) {
            return; // Skip invalid takes in batch
        }
        
        uint256 currentTime = block.timestamp;
        
        // Determine outcome
        Status newStatus;
        int256 pnlBasisPoints;
        
        if (currentTime >= take.expiresAt) {
            bool marketCapWentUp = exitMarketCap > take.entryMarketCap;
            bool predictionCorrect = (take.direction == Direction.UP && marketCapWentUp) ||
                                   (take.direction == Direction.DOWN && !marketCapWentUp);
            
            newStatus = predictionCorrect ? Status.WON : Status.LOST;
            
            if (take.direction == Direction.UP) {
                pnlBasisPoints = int256(((exitMarketCap - take.entryMarketCap) * 10000) / take.entryMarketCap);
            } else {
                pnlBasisPoints = int256(((take.entryMarketCap - exitMarketCap) * 10000) / take.entryMarketCap);
            }
        } else {
            newStatus = Status.EXPIRED;
            pnlBasisPoints = 0;
        }
        
        // Update take
        take.exitMarketCap = exitMarketCap;
        take.settledAt = currentTime;
        take.status = newStatus;
        take.pnlBasisPoints = pnlBasisPoints;
        
        // Update user stats
        UserStats storage stats = userStats[take.fid];
        stats.settledTakes++;
        
        if (newStatus == Status.WON) {
            stats.wonTakes++;
        }
        
        if (newStatus != Status.EXPIRED) {
            stats.totalPnlBasisPoints += pnlBasisPoints;
        }
        
        // Update global counters
        totalActiveTakes--;
        totalSettledTakes++;
        
        emit TakeSettled(takeId, take.fid, take.token, newStatus, exitMarketCap, pnlBasisPoints, currentTime);
    }
    
    // ========================================================================================
    // VIEW FUNCTIONS
    // ========================================================================================
    
    function getTake(uint256 takeId) external view returns (Take memory) {
        return takes[takeId];
    }
    
    function getUserTakes(uint256 fid) external view returns (uint256[] memory) {
        return userTakes[fid];
    }
    
    function getUserStats(uint256 fid) external view returns (UserStats memory) {
        return userStats[fid];
    }
    
    function getActiveTakes(uint256 fid) external view returns (Take[] memory) {
        uint256[] memory userTakeIds = userTakes[fid];
        
        // Count active takes first
        uint256 activeCount = 0;
        for (uint256 i = 0; i < userTakeIds.length; i++) {
            if (takes[userTakeIds[i]].status == Status.ACTIVE) {
                activeCount++;
            }
        }
        
        // Build active takes array
        Take[] memory activeTakes = new Take[](activeCount);
        uint256 index = 0;
        for (uint256 i = 0; i < userTakeIds.length; i++) {
            Take memory take = takes[userTakeIds[i]];
            if (take.status == Status.ACTIVE) {
                activeTakes[index] = take;
                index++;
            }
        }
        
        return activeTakes;
    }
    
    function getRecentTakes(uint256 offset, uint256 limit) external view returns (Take[] memory) {
        uint256 totalExisting = nextTakeId - 1;
        
        if (offset >= totalExisting) {
            return new Take[](0);
        }
        
        uint256 start = totalExisting - offset;
        uint256 count = limit;
        
        if (start < count) {
            count = start;
        }
        
        Take[] memory result = new Take[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = takes[start - i];
        }
        
        return result;
    }
    
    function getUserMFS(uint256 fid) external view returns (uint256) {
        return userStats[fid].mfsScore;
    }
    
    function getUserWinRate(uint256 fid) external view returns (uint256) {
        UserStats memory stats = userStats[fid];
        return stats.settledTakes > 0 ? (stats.wonTakes * 10000) / stats.settledTakes : 0;
    }
    
    function getExpiredTakes(uint256 maxResults) external view returns (uint256[] memory) {
        uint256[] memory expiredIds = new uint256[](maxResults);
        uint256 count = 0;
        uint256 currentTime = block.timestamp;
        
        // Search recent takes for expired ones
        for (uint256 i = nextTakeId - 1; i >= 1 && count < maxResults; i--) {
            Take memory take = takes[i];
            if (take.status == Status.ACTIVE && currentTime >= take.expiresAt) {
                expiredIds[count] = i;
                count++;
            }
            if (i == 1) break; // Prevent underflow
        }
        
        // Resize array to actual count
        uint256[] memory result = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = expiredIds[i];
        }
        
        return result;
    }
    
    /**
     * @notice Get contract statistics
     */
    function getContractStats() external view returns (
        uint256 _totalTakes,
        uint256 _totalActiveTakes,
        uint256 _totalSettledTakes
    ) {
        return (totalTakes, totalActiveTakes, totalSettledTakes);
    }
}