// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title Project Lighthouse V3 - Memetic Signal Protocol
 * @notice A trustless system for recording and tracking cryptocurrency price predictions
 * @dev This contract serves as an immutable ledger for crypto "calls" - predictions about
 *      whether token prices will go UP or DOWN within specific timeframes. The goal is to
 *      create accountability for crypto influencers and traders by permanently recording
 *      their predictions on-chain, enabling the calculation of Memetic Footprint Scores (MFS)
 *      based on prediction accuracy over time.
 *      
 *      Key improvements in V3:
 *      - Timeframe-based predictions (24h, 7d, 30d)
 *      - Entry price recording for accurate P&L calculation
 *      - Automatic settlement system
 *      - Enhanced user statistics tracking
 *      - Optimized for simple UP/DOWN predictions made through miniapp interface
 */
contract ProjectLighthouseV3 is Ownable {
    
    /**
     * @notice Prediction direction for token price movement
     */
    enum Direction { UP, DOWN }
    
    /**
     * @notice Prediction timeframe for evaluation
     */
    enum Timeframe { HOURS_24, DAYS_7, DAYS_30 }
    
    /**
     * @notice Signal status for tracking lifecycle
     */
    enum Status { ACTIVE, WON, LOST, EXPIRED }
    
    /**
     * @notice Core data structure representing a single price prediction
     * @dev Enhanced structure for timeframe-based predictions with entry price tracking
     * 
     * @param fid Farcaster ID - unique identifier from the Farcaster social protocol
     * @param token Contract address of the ERC-20 token being predicted
     * @param ticker Human-readable token symbol (e.g., "ETH", "USDC", "PEPE")
     * @param direction User's prediction - UP (bullish) or DOWN (bearish)
     * @param timeframe How long the prediction is valid (24h, 7d, 30d)
     * @param entryPrice Token price when prediction was made (scaled by 1e18)
     * @param exitPrice Token price when prediction was settled (scaled by 1e18)
     * @param createdAt Block timestamp when the prediction was made
     * @param expiresAt Block timestamp when the prediction expires
     * @param settledAt Block timestamp when the prediction was resolved (0 if not settled)
     * @param status Current status of the prediction
     * @param pnlBasisPoints P&L in basis points (10000 = 100%, negative for losses)
     */
    struct Signal {
        uint256 fid;
        address token;
        string ticker;
        Direction direction;
        Timeframe timeframe;
        uint256 entryPrice;
        uint256 exitPrice;
        uint256 createdAt;
        uint256 expiresAt;
        uint256 settledAt;
        Status status;
        int256 pnlBasisPoints;
    }
    
    /**
     * @notice User statistics for MFS calculation
     * @param totalCalls Total number of predictions made
     * @param settledCalls Number of resolved predictions  
     * @param wonCalls Number of winning predictions
     * @param totalPnlBasisPoints Cumulative P&L across all settled calls
     * @param lastCallAt Timestamp of most recent prediction
     * @param mfsScore Cached Memetic Footprint Score (0-10000 basis points)
     * @param mfsLastUpdated When MFS was last calculated
     */
    struct UserStats {
        uint256 totalCalls;
        uint256 settledCalls;
        uint256 wonCalls;
        int256 totalPnlBasisPoints;
        uint256 lastCallAt;
        uint256 mfsScore;
        uint256 mfsLastUpdated;
    }
    
    // Data storage mappings
    mapping(uint256 => Signal) public signals;           // signalId => Signal data
    mapping(uint256 => uint256[]) public userSignals;    // fid => array of signalIds
    mapping(address => uint256[]) public tokenSignals;   // token => array of signalIds
    mapping(uint256 => UserStats) public userStats;      // fid => user statistics
    
    // Global counters
    uint256 public nextSignalId = 1;
    uint256 public totalSignals;
    uint256 public totalActiveSignals;
    uint256 public totalSettledSignals;
    
    // Configuration
    mapping(Timeframe => uint256) public timeframeDurations;  // Timeframe => seconds
    uint256 public constant MFS_DECIMALS = 10000;  // MFS score precision (basis points)
    
    /**
     * @notice Emitted when a user creates a new price prediction
     */
    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed token,
        string ticker,
        Direction direction,
        Timeframe timeframe,
        uint256 entryPrice,
        uint256 expiresAt,
        uint256 timestamp
    );
    
    /**
     * @notice Emitted when a signal is resolved
     */
    event SignalSettled(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed token,
        Status status,
        uint256 exitPrice,
        int256 pnlBasisPoints,
        uint256 settledAt
    );
    
    /**
     * @notice Emitted when user MFS score is updated
     */
    event MFSUpdated(
        uint256 indexed fid,
        uint256 newScore,
        uint256 totalCalls,
        uint256 wonCalls,
        uint256 timestamp
    );
    
    // Custom errors
    error InvalidFid();
    error InvalidToken();
    error InvalidTicker();
    error InvalidPrice();
    error SignalNotFound();
    error SignalNotActive();
    error SignalNotExpired();
    error ArrayLengthMismatch();
    error InvalidTimeframe();
    
    /**
     * @notice Initialize the contract with timeframe durations
     */
    constructor() Ownable(msg.sender) {
        // Set timeframe durations in seconds
        timeframeDurations[Timeframe.HOURS_24] = 24 hours;
        timeframeDurations[Timeframe.DAYS_7] = 7 days;
        timeframeDurations[Timeframe.DAYS_30] = 30 days;
    }
    
    /**
     * @notice Create a new price prediction with timeframe and entry price
     * @param fid Farcaster ID of the user making the prediction
     * @param token Contract address of the token being predicted
     * @param ticker Token symbol for display
     * @param direction Prediction direction (UP or DOWN)
     * @param timeframe How long the prediction is valid
     * @param entryPrice Current token price when making prediction (scaled by 1e18)
     */
    function makeCall(
        uint256 fid,
        address token,
        string calldata ticker,
        Direction direction,
        Timeframe timeframe,
        uint256 entryPrice
    ) external {
        // Input validation
        if (fid == 0) revert InvalidFid();
        if (token == address(0)) revert InvalidToken();
        if (bytes(ticker).length == 0) revert InvalidTicker();
        if (entryPrice == 0) revert InvalidPrice();
        
        uint256 currentTime = block.timestamp;
        uint256 duration = timeframeDurations[timeframe];
        uint256 expiresAt = currentTime + duration;
        
        // Create signal
        signals[nextSignalId] = Signal({
            fid: fid,
            token: token,
            ticker: ticker,
            direction: direction,
            timeframe: timeframe,
            entryPrice: entryPrice,
            exitPrice: 0,
            createdAt: currentTime,
            expiresAt: expiresAt,
            settledAt: 0,
            status: Status.ACTIVE,
            pnlBasisPoints: 0
        });
        
        // Update mappings
        userSignals[fid].push(nextSignalId);
        tokenSignals[token].push(nextSignalId);
        
        // Update user stats
        UserStats storage stats = userStats[fid];
        stats.totalCalls++;
        stats.lastCallAt = currentTime;
        
        // Update global counters
        totalSignals++;
        totalActiveSignals++;
        
        emit SignalCreated(
            nextSignalId,
            fid,
            token,
            ticker,
            direction,
            timeframe,
            entryPrice,
            expiresAt,
            currentTime
        );
        
        nextSignalId++;
    }
    
    /**
     * @notice Settle a signal with final price and calculate outcome
     * @param signalId The signal to settle
     * @param exitPrice Final token price for settlement (scaled by 1e18)
     */
    function settleSignal(uint256 signalId, uint256 exitPrice) external onlyOwner {
        Signal storage signal = signals[signalId];
        
        if (signal.fid == 0) revert SignalNotFound();
        if (signal.status != Status.ACTIVE) revert SignalNotActive();
        if (exitPrice == 0) revert InvalidPrice();
        
        uint256 currentTime = block.timestamp;
        
        // Determine outcome based on direction and price movement
        Status newStatus;
        int256 pnlBasisPoints;
        
        if (currentTime >= signal.expiresAt) {
            // Signal expired, calculate win/loss
            bool priceWentUp = exitPrice > signal.entryPrice;
            bool predictionCorrect = (signal.direction == Direction.UP && priceWentUp) ||
                                   (signal.direction == Direction.DOWN && !priceWentUp);
            
            newStatus = predictionCorrect ? Status.WON : Status.LOST;
            
            // Calculate P&L in basis points
            if (signal.direction == Direction.UP) {
                pnlBasisPoints = int256(((exitPrice - signal.entryPrice) * 10000) / signal.entryPrice);
            } else {
                pnlBasisPoints = int256(((signal.entryPrice - exitPrice) * 10000) / signal.entryPrice);
            }
        } else {
            // Signal settled early - mark as expired
            newStatus = Status.EXPIRED;
            pnlBasisPoints = 0;
        }
        
        // Update signal
        signal.exitPrice = exitPrice;
        signal.settledAt = currentTime;
        signal.status = newStatus;
        signal.pnlBasisPoints = pnlBasisPoints;
        
        // Update user stats
        UserStats storage stats = userStats[signal.fid];
        stats.settledCalls++;
        if (newStatus == Status.WON) {
            stats.wonCalls++;
        }
        if (newStatus != Status.EXPIRED) {
            stats.totalPnlBasisPoints += pnlBasisPoints;
        }
        
        // Update global counters
        totalActiveSignals--;
        totalSettledSignals++;
        
        emit SignalSettled(
            signalId,
            signal.fid,
            signal.token,
            newStatus,
            exitPrice,
            pnlBasisPoints,
            currentTime
        );
        
        // Update user's MFS score
        _updateMFS(signal.fid);
    }
    
    /**
     * @notice Batch settle multiple signals efficiently
     */
    function batchSettleSignals(
        uint256[] calldata signalIds,
        uint256[] calldata exitPrices
    ) external onlyOwner {
        if (signalIds.length != exitPrices.length) revert ArrayLengthMismatch();
        
        for (uint256 i = 0; i < signalIds.length; i++) {
            // Use internal function to avoid repeated validations
            _settleSignalInternal(signalIds[i], exitPrices[i]);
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
     * @dev MFS = (winRate * 40% + consistency * 20% + recentPerformance * 30% + riskAdjusted * 10%) * 10000
     */
    function _updateMFS(uint256 fid) internal {
        UserStats storage stats = userStats[fid];
        
        if (stats.settledCalls < 5) {
            // Need minimum 5 settled calls for meaningful MFS
            stats.mfsScore = 0;
            stats.mfsLastUpdated = block.timestamp;
            return;
        }
        
        // Base win rate (40% weight)
        uint256 winRate = (stats.wonCalls * 10000) / stats.settledCalls;
        
        // Consistency factor (20% weight) - based on total activity
        uint256 consistency = stats.settledCalls > 20 ? 10000 : (stats.settledCalls * 500);
        
        // Recent performance (30% weight) - exponential decay for older signals
        uint256 recentPerformance = _calculateRecentPerformance(fid);
        
        // Risk-adjusted returns (10% weight) - bonus for positive total P&L
        uint256 riskAdjusted = 0;
        if (stats.totalPnlBasisPoints > 0) {
            riskAdjusted = uint256(stats.totalPnlBasisPoints) / stats.settledCalls;
            if (riskAdjusted > 10000) riskAdjusted = 10000; // Cap at 100%
        }
        
        // Calculate weighted MFS
        uint256 mfsScore = (winRate * 40 + consistency * 20 + recentPerformance * 30 + riskAdjusted * 10) / 100;
        
        stats.mfsScore = mfsScore;
        stats.mfsLastUpdated = block.timestamp;
        
        emit MFSUpdated(fid, mfsScore, stats.totalCalls, stats.wonCalls, block.timestamp);
    }
    
    /**
     * @notice Calculate recent performance with time decay
     */
    function _calculateRecentPerformance(uint256 fid) internal view returns (uint256) {
        uint256[] memory userSignalIds = userSignals[fid];
        if (userSignalIds.length == 0) return 0;
        
        uint256 recentWins = 0;
        uint256 recentTotal = 0;
        
        // Look at last 10 signals or all signals if less than 10
        uint256 startIndex = userSignalIds.length > 10 ? userSignalIds.length - 10 : 0;
        
        for (uint256 i = startIndex; i < userSignalIds.length; i++) {
            Signal memory signal = signals[userSignalIds[i]];
            if (signal.status == Status.WON || signal.status == Status.LOST) {
                recentTotal++;
                if (signal.status == Status.WON) {
                    recentWins++;
                }
            }
        }
        
        return recentTotal > 0 ? (recentWins * 10000) / recentTotal : 0;
    }
    
    /**
     * @notice Internal settle function for batch operations
     */
    function _settleSignalInternal(uint256 signalId, uint256 exitPrice) internal {
        Signal storage signal = signals[signalId];
        
        if (signal.fid == 0 || signal.status != Status.ACTIVE || exitPrice == 0) {
            return; // Skip invalid signals in batch
        }
        
        uint256 currentTime = block.timestamp;
        
        // Determine outcome
        Status newStatus;
        int256 pnlBasisPoints;
        
        if (currentTime >= signal.expiresAt) {
            bool priceWentUp = exitPrice > signal.entryPrice;
            bool predictionCorrect = (signal.direction == Direction.UP && priceWentUp) ||
                                   (signal.direction == Direction.DOWN && !priceWentUp);
            
            newStatus = predictionCorrect ? Status.WON : Status.LOST;
            
            if (signal.direction == Direction.UP) {
                pnlBasisPoints = int256(((exitPrice - signal.entryPrice) * 10000) / signal.entryPrice);
            } else {
                pnlBasisPoints = int256(((signal.entryPrice - exitPrice) * 10000) / signal.entryPrice);
            }
        } else {
            newStatus = Status.EXPIRED;
            pnlBasisPoints = 0;
        }
        
        // Update signal
        signal.exitPrice = exitPrice;
        signal.settledAt = currentTime;
        signal.status = newStatus;
        signal.pnlBasisPoints = pnlBasisPoints;
        
        // Update user stats
        UserStats storage stats = userStats[signal.fid];
        stats.settledCalls++;
        if (newStatus == Status.WON) {
            stats.wonCalls++;
        }
        if (newStatus != Status.EXPIRED) {
            stats.totalPnlBasisPoints += pnlBasisPoints;
        }
        
        // Update global counters
        totalActiveSignals--;
        totalSettledSignals++;
        
        emit SignalSettled(signalId, signal.fid, signal.token, newStatus, exitPrice, pnlBasisPoints, currentTime);
    }
    
    // ========================================================================================
    // VIEW FUNCTIONS
    // ========================================================================================
    
    function getSignal(uint256 signalId) external view returns (Signal memory) {
        return signals[signalId];
    }
    
    function getUserSignals(uint256 fid) external view returns (uint256[] memory) {
        return userSignals[fid];
    }
    
    function getUserStats(uint256 fid) external view returns (UserStats memory) {
        return userStats[fid];
    }
    
    function getActiveSignals(uint256 fid) external view returns (Signal[] memory) {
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
    
    function getRecentSignals(uint256 offset, uint256 limit) external view returns (Signal[] memory) {
        uint256 totalExisting = nextSignalId - 1;
        
        if (offset >= totalExisting) {
            return new Signal[](0);
        }
        
        uint256 start = totalExisting - offset;
        uint256 count = limit;
        
        if (start < count) {
            count = start;
        }
        
        Signal[] memory result = new Signal[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = signals[start - i];
        }
        
        return result;
    }
    
    function getUserMFS(uint256 fid) external view returns (uint256) {
        return userStats[fid].mfsScore;
    }
    
    function getUserWinRate(uint256 fid) external view returns (uint256) {
        UserStats memory stats = userStats[fid];
        return stats.settledCalls > 0 ? (stats.wonCalls * 10000) / stats.settledCalls : 0;
    }
    
    function getExpiredSignals(uint256 maxResults) external view returns (uint256[] memory) {
        uint256[] memory expiredIds = new uint256[](maxResults);
        uint256 count = 0;
        uint256 currentTime = block.timestamp;
        
        // Search recent signals for expired ones
        for (uint256 i = nextSignalId - 1; i >= 1 && count < maxResults; i--) {
            Signal memory signal = signals[i];
            if (signal.status == Status.ACTIVE && currentTime >= signal.expiresAt) {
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
}