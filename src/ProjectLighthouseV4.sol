// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title Project Lighthouse V4 - Market Cap Prediction Protocol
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
 *      - SKIN IN THE GAME: Staking mechanism to prevent gaming
 */
contract ProjectLighthouseV4 is Ownable, ReentrancyGuard {
    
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
     * @dev Simplified structure focused on market cap tracking with staking
     * 
     * @param fid Farcaster ID - unique identifier from the Farcaster social protocol
     * @param token Contract address of the ERC-20 token being predicted
     * @param direction User's prediction - UP (bullish) or DOWN (bearish)
     * @param timeframe How long the prediction is valid (1d, 7d, 30d)
     * @param entryMarketCap Token market cap when prediction was made (in USD, scaled by 1e18)
     * @param exitMarketCap Token market cap when prediction was settled (in USD, scaled by 1e18)
     * @param createdAt Block timestamp when the prediction was made
     * @param expiresAt Block timestamp when the prediction expires
     * @param settledAt Block timestamp when the prediction was resolved (0 if not settled)
     * @param status Current status of the prediction
     * @param pnlBasisPoints P&L in basis points (10000 = 100%, negative for losses)
     * @param stakeAmount Amount of ETH staked for this take
     * @param confidenceLevel User's confidence level (affects stake multiplier)
     */
    struct Take {
        uint256 fid;
        address token;
        Direction direction;
        Timeframe timeframe;
        uint256 entryMarketCap;
        uint256 exitMarketCap;
        uint256 createdAt;
        uint256 expiresAt;
        uint256 settledAt;
        Status status;
        int256 pnlBasisPoints;
        uint256 stakeAmount;
        uint256 confidenceLevel; // 1-10 scale, affects stake multiplier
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
     * @param totalStaked Total amount of ETH currently staked
     * @param totalEarned Total ETH earned from winning takes
     * @param totalLost Total ETH lost from losing takes
     * @param reputationBond Amount of ETH locked as reputation bond
     * @param bondLockedUntil Timestamp until which reputation bond is locked
     */
    struct UserStats {
        uint256 totalTakes;
        uint256 settledTakes;
        uint256 wonTakes;
        int256 totalPnlBasisPoints;
        uint256 lastTakeAt;
        uint256 mfsScore;
        uint256 mfsLastUpdated;
        uint256 totalStaked;
        uint256 totalEarned;
        uint256 totalLost;
        uint256 reputationBond;
        uint256 bondLockedUntil;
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
    uint256 public totalStaked;
    uint256 public totalEarned;
    uint256 public totalLost;
    
    // Configuration
    mapping(Timeframe => uint256) public timeframeDurations;  // Timeframe => seconds
    uint256 public constant MFS_DECIMALS = 10000;  // MFS score precision (basis points)
    
    // Staking configuration
    uint256 public minStakeAmount = 0.01 ether;           // Minimum stake per take
    uint256 public maxStakeAmount = 10 ether;             // Maximum stake per take
    uint256 public reputationBondAmount = 0.1 ether;      // Required reputation bond
    uint256 public bondLockDuration = 30 days;            // How long bond is locked
    uint256 public confidenceMultiplier = 1000;           // Basis points for confidence scaling
    uint256 public penaltyMultiplier = 2000;              // Basis points for penalties (20%)
    uint256 public rewardMultiplier = 1500;               // Basis points for rewards (15%)
    
    /**
     * @notice Emitted when a user creates a new market cap prediction
     */
    event TakeCreated(
        uint256 indexed takeId,
        uint256 indexed fid,
        address indexed token,
        Direction direction,
        Timeframe timeframe,
        uint256 entryMarketCap,
        uint256 stakeAmount,
        uint256 confidenceLevel,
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
        uint256 stakeReturned,
        uint256 penaltyOrReward,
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
    
    /**
     * @notice Emitted when reputation bond is locked/unlocked
     */
    event ReputationBondUpdated(
        uint256 indexed fid,
        uint256 bondAmount,
        uint256 lockedUntil,
        bool isLocked,
        uint256 timestamp
    );
    
    // Custom errors
    error InvalidFid();
    error InvalidToken();
    error InvalidMarketCap();
    error InvalidStakeAmount();
    error InvalidConfidenceLevel();
    error InsufficientReputationBond();
    error BondStillLocked();
    error TakeNotFound();
    error TakeNotActive();
    error TakeNotExpired();
    error ArrayLengthMismatch();
    error InvalidTimeframe();
    error InsufficientBalance();
    error TransferFailed();
    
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
     * @notice Lock reputation bond for a user
     * @param fid Farcaster ID of the user
     */
    function lockReputationBond(uint256 fid) external payable nonReentrant {
        if (fid == 0) revert InvalidFid();
        if (msg.value != reputationBondAmount) revert InvalidStakeAmount();
        
        UserStats storage stats = userStats[fid];
        if (stats.reputationBond > 0) revert InsufficientReputationBond();
        
        stats.reputationBond = msg.value;
        stats.bondLockedUntil = block.timestamp + bondLockDuration;
        
        emit ReputationBondUpdated(fid, msg.value, stats.bondLockedUntil, true, block.timestamp);
    }
    
    /**
     * @notice Unlock reputation bond (only after lock period)
     * @param fid Farcaster ID of the user
     */
    function unlockReputationBond(uint256 fid) external nonReentrant {
        if (fid == 0) revert InvalidFid();
        
        UserStats storage stats = userStats[fid];
        if (stats.reputationBond == 0) revert InsufficientReputationBond();
        if (block.timestamp < stats.bondLockedUntil) revert BondStillLocked();
        
        uint256 bondAmount = stats.reputationBond;
        stats.reputationBond = 0;
        stats.bondLockedUntil = 0;
        
        (bool success, ) = payable(msg.sender).call{value: bondAmount}("");
        if (!success) revert TransferFailed();
        
        emit ReputationBondUpdated(fid, 0, 0, false, block.timestamp);
    }
    
    /**
     * @notice Create a new market cap prediction with staking
     * @param fid Farcaster ID of the user making the prediction
     * @param token Contract address of the token being predicted
     * @param direction Prediction direction (UP or DOWN)
     * @param timeframe How long the prediction is valid
     * @param entryMarketCap Current token market cap when making prediction (in USD, scaled by 1e18)
     * @param confidenceLevel User's confidence level (1-10, affects stake multiplier)
     */
    function makeTake(
        uint256 fid,
        address token,
        Direction direction,
        Timeframe timeframe,
        uint256 entryMarketCap,
        uint256 confidenceLevel
    ) external payable nonReentrant {
        // Input validation
        if (fid == 0) revert InvalidFid();
        if (token == address(0)) revert InvalidToken();
        if (entryMarketCap == 0) revert InvalidMarketCap();
        if (confidenceLevel < 1 || confidenceLevel > 10) revert InvalidConfidenceLevel();
        
        // Check reputation bond
        UserStats storage stats = userStats[fid];
        if (stats.reputationBond == 0) revert InsufficientReputationBond();
        
        // Calculate required stake based on confidence level
        uint256 baseStake = minStakeAmount;
        uint256 confidenceBonus = (baseStake * confidenceLevel * confidenceMultiplier) / 10000;
        uint256 requiredStake = baseStake + confidenceBonus;
        
        if (requiredStake > maxStakeAmount) {
            requiredStake = maxStakeAmount;
        }
        
        if (msg.value != requiredStake) revert InvalidStakeAmount();
        
        uint256 currentTime = block.timestamp;
        uint256 duration = timeframeDurations[timeframe];
        uint256 expiresAt = currentTime + duration;
        
        // Create take
        takes[nextTakeId] = Take({
            fid: fid,
            token: token,
            direction: direction,
            timeframe: timeframe,
            entryMarketCap: entryMarketCap,
            exitMarketCap: 0,
            createdAt: currentTime,
            expiresAt: expiresAt,
            settledAt: 0,
            status: Status.ACTIVE,
            pnlBasisPoints: 0,
            stakeAmount: requiredStake,
            confidenceLevel: confidenceLevel
        });
        
        // Update mappings
        userTakes[fid].push(nextTakeId);
        tokenTakes[token].push(nextTakeId);
        
        // Update user stats
        stats.totalTakes++;
        stats.lastTakeAt = currentTime;
        stats.totalStaked += requiredStake;
        
        // Update global counters
        totalTakes++;
        totalActiveTakes++;
        totalStaked += requiredStake;
        
        emit TakeCreated(
            nextTakeId,
            fid,
            token,
            direction,
            timeframe,
            entryMarketCap,
            requiredStake,
            confidenceLevel,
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
    function settleTake(uint256 takeId, uint256 exitMarketCap) external onlyOwner nonReentrant {
        Take storage take = takes[takeId];
        
        if (take.fid == 0) revert TakeNotFound();
        if (take.status != Status.ACTIVE) revert TakeNotActive();
        if (exitMarketCap == 0) revert InvalidMarketCap();
        
        uint256 currentTime = block.timestamp;
        
        // Determine outcome based on direction and market cap movement
        Status newStatus;
        int256 pnlBasisPoints;
        uint256 stakeReturned;
        uint256 penaltyOrReward;
        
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
            
            // Calculate stake returns and penalties/rewards
            if (predictionCorrect) {
                // Winner: return stake + reward
                uint256 reward = (take.stakeAmount * rewardMultiplier) / 10000;
                stakeReturned = take.stakeAmount + reward;
                penaltyOrReward = reward;
            } else {
                // Loser: return stake - penalty
                uint256 penalty = (take.stakeAmount * penaltyMultiplier) / 10000;
                stakeReturned = take.stakeAmount - penalty;
                penaltyOrReward = penalty;
            }
        } else {
            // Take settled early - mark as expired, return stake with small penalty
            newStatus = Status.EXPIRED;
            pnlBasisPoints = 0;
            uint256 earlyPenalty = (take.stakeAmount * 500) / 10000; // 5% penalty for early settlement
            stakeReturned = take.stakeAmount - earlyPenalty;
            penaltyOrReward = earlyPenalty;
        }
        
        // Update take
        take.exitMarketCap = exitMarketCap;
        take.settledAt = currentTime;
        take.status = newStatus;
        take.pnlBasisPoints = pnlBasisPoints;
        
        // Update user stats
        UserStats storage stats = userStats[take.fid];
        stats.settledTakes++;
        stats.totalStaked -= take.stakeAmount;
        
        if (newStatus == Status.WON) {
            stats.wonTakes++;
            stats.totalEarned += penaltyOrReward;
            totalEarned += penaltyOrReward;
        } else if (newStatus == Status.LOST) {
            stats.totalLost += penaltyOrReward;
            totalLost += penaltyOrReward;
        }
        
        if (newStatus != Status.EXPIRED) {
            stats.totalPnlBasisPoints += pnlBasisPoints;
        }
        
        // Update global counters
        totalActiveTakes--;
        totalSettledTakes++;
        totalStaked -= take.stakeAmount;
        
        // Return stake to user
        if (stakeReturned > 0) {
            (bool success, ) = payable(msg.sender).call{value: stakeReturned}("");
            if (!success) revert TransferFailed();
        }
        
        emit TakeSettled(
            takeId,
            take.fid,
            take.token,
            newStatus,
            exitMarketCap,
            pnlBasisPoints,
            stakeReturned,
            penaltyOrReward,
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
     * @notice Update staking configuration (owner only)
     */
    function updateStakingConfig(
        uint256 _minStakeAmount,
        uint256 _maxStakeAmount,
        uint256 _reputationBondAmount,
        uint256 _bondLockDuration,
        uint256 _confidenceMultiplier,
        uint256 _penaltyMultiplier,
        uint256 _rewardMultiplier
    ) external onlyOwner {
        minStakeAmount = _minStakeAmount;
        maxStakeAmount = _maxStakeAmount;
        reputationBondAmount = _reputationBondAmount;
        bondLockDuration = _bondLockDuration;
        confidenceMultiplier = _confidenceMultiplier;
        penaltyMultiplier = _penaltyMultiplier;
        rewardMultiplier = _rewardMultiplier;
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
     * @dev MFS = (winRate * 30% + consistency * 20% + recentPerformance * 25% + riskAdjusted * 15% + stakingCommitment * 10%) * 10000
     */
    function _updateMFS(uint256 fid) internal {
        UserStats storage stats = userStats[fid];
        
        if (stats.settledTakes < 5) {
            // Need minimum 5 settled takes for meaningful MFS
            stats.mfsScore = 0;
            stats.mfsLastUpdated = block.timestamp;
            return;
        }
        
        // Base win rate (30% weight)
        uint256 winRate = (stats.wonTakes * 10000) / stats.settledTakes;
        
        // Consistency factor (20% weight) - based on total activity
        uint256 consistency = stats.settledTakes > 20 ? 10000 : (stats.settledTakes * 500);
        
        // Recent performance (25% weight) - exponential decay for older takes
        uint256 recentPerformance = _calculateRecentPerformance(fid);
        
        // Risk-adjusted returns (15% weight) - bonus for positive total P&L
        uint256 riskAdjusted = 0;
        if (stats.totalPnlBasisPoints > 0) {
            riskAdjusted = uint256(stats.totalPnlBasisPoints) / stats.settledTakes;
            if (riskAdjusted > 10000) riskAdjusted = 10000; // Cap at 100%
        }
        
        // Staking commitment (10% weight) - bonus for higher stakes
        uint256 stakingCommitment = 0;
        if (stats.totalStaked > 0) {
            uint256 avgStake = stats.totalStaked / stats.totalTakes;
            stakingCommitment = (avgStake * 10000) / maxStakeAmount;
            if (stakingCommitment > 10000) stakingCommitment = 10000;
        }
        
        // Calculate weighted MFS
        uint256 mfsScore = (winRate * 30 + consistency * 20 + recentPerformance * 25 + riskAdjusted * 15 + stakingCommitment * 10) / 100;
        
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
        uint256 stakeReturned;
        uint256 penaltyOrReward;
        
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
            
            // Calculate stake returns and penalties/rewards
            if (predictionCorrect) {
                uint256 reward = (take.stakeAmount * rewardMultiplier) / 10000;
                stakeReturned = take.stakeAmount + reward;
                penaltyOrReward = reward;
            } else {
                uint256 penalty = (take.stakeAmount * penaltyMultiplier) / 10000;
                stakeReturned = take.stakeAmount - penalty;
                penaltyOrReward = penalty;
            }
        } else {
            newStatus = Status.EXPIRED;
            pnlBasisPoints = 0;
            uint256 earlyPenalty = (take.stakeAmount * 500) / 10000;
            stakeReturned = take.stakeAmount - earlyPenalty;
            penaltyOrReward = earlyPenalty;
        }
        
        // Update take
        take.exitMarketCap = exitMarketCap;
        take.settledAt = currentTime;
        take.status = newStatus;
        take.pnlBasisPoints = pnlBasisPoints;
        
        // Update user stats
        UserStats storage stats = userStats[take.fid];
        stats.settledTakes++;
        stats.totalStaked -= take.stakeAmount;
        
        if (newStatus == Status.WON) {
            stats.wonTakes++;
            stats.totalEarned += penaltyOrReward;
            totalEarned += penaltyOrReward;
        } else if (newStatus == Status.LOST) {
            stats.totalLost += penaltyOrReward;
            totalLost += penaltyOrReward;
        }
        
        if (newStatus != Status.EXPIRED) {
            stats.totalPnlBasisPoints += pnlBasisPoints;
        }
        
        // Update global counters
        totalActiveTakes--;
        totalSettledTakes++;
        totalStaked -= take.stakeAmount;
        
        emit TakeSettled(takeId, take.fid, take.token, newStatus, exitMarketCap, pnlBasisPoints, stakeReturned, penaltyOrReward, currentTime);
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
     * @notice Calculate required stake for a given confidence level
     */
    function calculateRequiredStake(uint256 confidenceLevel) external view returns (uint256) {
        if (confidenceLevel < 1 || confidenceLevel > 10) revert InvalidConfidenceLevel();
        
        uint256 baseStake = minStakeAmount;
        uint256 confidenceBonus = (baseStake * confidenceLevel * confidenceMultiplier) / 10000;
        uint256 requiredStake = baseStake + confidenceBonus;
        
        return requiredStake > maxStakeAmount ? maxStakeAmount : requiredStake;
    }
    
    /**
     * @notice Get contract statistics
     */
    function getContractStats() external view returns (
        uint256 _totalTakes,
        uint256 _totalActiveTakes,
        uint256 _totalSettledTakes,
        uint256 _totalStaked,
        uint256 _totalEarned,
        uint256 _totalLost
    ) {
        return (totalTakes, totalActiveTakes, totalSettledTakes, totalStaked, totalEarned, totalLost);
    }
    
    /**
     * @notice Emergency withdrawal function for owner (only for stuck funds)
     */
    function emergencyWithdraw() external onlyOwner {
        uint256 balance = address(this).balance;
        (bool success, ) = payable(owner()).call{value: balance}("");
        if (!success) revert TransferFailed();
    }
    
    /**
     * @notice Receive function to accept ETH
     */
    receive() external payable {}
}