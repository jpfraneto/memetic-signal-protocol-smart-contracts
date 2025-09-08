// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title Project Lighthouse V7 - Pure Signal Protocol
 * @notice Ultra-simplified system for recording market cap predictions with staking
 * @dev Back to basics: just signals with skin in the game. No portfolio tracking,
 *      no complex metadata - pure signal recording with economic incentives.
 */
contract ProjectLighthouseV7 is Ownable, ReentrancyGuard {
    
    enum Direction { UP, DOWN }
    enum Timeframe { DAYS_1, DAYS_7, DAYS_30 }
    enum Status { ACTIVE, WON, LOST, EXPIRED }
    
    /**
     * @notice Core signal structure - everything needed for a prediction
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
        uint256 confidenceLevel;
    }
    
    /**
     * @notice Minimal user stats
     */
    struct UserStats {
        uint256 totalTakes;
        uint256 settledTakes;
        uint256 wonTakes;
        int256 totalPnlBasisPoints;
        uint256 totalStaked;
        uint256 reputationBond;
        uint256 bondLockedUntil;
    }
    
    // Storage
    mapping(uint256 => Take) public takes;
    mapping(uint256 => uint256[]) public userTakes;
    mapping(uint256 => UserStats) public userStats;
    
    // Counters
    uint256 public nextTakeId = 1;
    uint256 public totalTakes;
    uint256 public totalActiveTakes;
    
    // Config
    mapping(Timeframe => uint256) public timeframeDurations;
    uint256 public minStakeAmount = 0.01 ether;
    uint256 public maxStakeAmount = 10 ether;
    uint256 public reputationBondAmount = 0.1 ether;
    uint256 public bondLockDuration = 30 days;
    uint256 public confidenceMultiplier = 1000;
    uint256 public penaltyMultiplier = 2000;
    uint256 public rewardMultiplier = 1500;
    
    event TakeCreated(
        uint256 indexed takeId,
        uint256 indexed fid,
        address indexed token,
        Direction direction,
        Timeframe timeframe,
        uint256 entryMarketCap,
        uint256 stakeAmount,
        uint256 confidenceLevel,
        uint256 expiresAt
    );
    
    event TakeSettled(
        uint256 indexed takeId,
        uint256 indexed fid,
        Status status,
        uint256 exitMarketCap,
        int256 pnlBasisPoints,
        uint256 stakeReturned
    );
    
    error InvalidFid();
    error InvalidToken();
    error InvalidMarketCap();
    error InvalidStakeAmount();
    error InvalidConfidenceLevel();
    error InsufficientReputationBond();
    error TakeNotFound();
    error TakeNotActive();
    error TransferFailed();
    
    constructor() Ownable(msg.sender) {
        timeframeDurations[Timeframe.DAYS_1] = 1 days;
        timeframeDurations[Timeframe.DAYS_7] = 7 days;
        timeframeDurations[Timeframe.DAYS_30] = 30 days;
    }
    
    /**
     * @notice Lock reputation bond
     */
    function lockReputationBond(uint256 fid) external payable nonReentrant {
        if (fid == 0) revert InvalidFid();
        if (msg.value != reputationBondAmount) revert InvalidStakeAmount();
        
        UserStats storage stats = userStats[fid];
        if (stats.reputationBond > 0) revert InsufficientReputationBond();
        
        stats.reputationBond = msg.value;
        stats.bondLockedUntil = block.timestamp + bondLockDuration;
    }
    
    /**
     * @notice Make a signal - the core function
     */
    function makeTake(
        uint256 fid,
        address token,
        Direction direction,
        Timeframe timeframe,
        uint256 entryMarketCap,
        uint256 confidenceLevel
    ) external payable nonReentrant {
        if (fid == 0) revert InvalidFid();
        if (token == address(0)) revert InvalidToken();
        if (entryMarketCap == 0) revert InvalidMarketCap();
        if (confidenceLevel < 1 || confidenceLevel > 10) revert InvalidConfidenceLevel();
        
        UserStats storage stats = userStats[fid];
        if (stats.reputationBond == 0) revert InsufficientReputationBond();
        
        // Calculate stake
        uint256 baseStake = minStakeAmount;
        uint256 confidenceBonus = (baseStake * confidenceLevel * confidenceMultiplier) / 10000;
        uint256 requiredStake = baseStake + confidenceBonus;
        if (requiredStake > maxStakeAmount) requiredStake = maxStakeAmount;
        if (msg.value != requiredStake) revert InvalidStakeAmount();
        
        uint256 currentTime = block.timestamp;
        uint256 expiresAt = currentTime + timeframeDurations[timeframe];
        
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
        
        userTakes[fid].push(nextTakeId);
        stats.totalTakes++;
        stats.totalStaked += requiredStake;
        totalTakes++;
        totalActiveTakes++;
        
        emit TakeCreated(
            nextTakeId,
            fid,
            token,
            direction,
            timeframe,
            entryMarketCap,
            requiredStake,
            confidenceLevel,
            expiresAt
        );
        
        nextTakeId++;
    }
    
    /**
     * @notice Settle take
     */
    function settleTake(uint256 takeId, uint256 exitMarketCap) external onlyOwner nonReentrant {
        Take storage take = takes[takeId];
        if (take.fid == 0) revert TakeNotFound();
        if (take.status != Status.ACTIVE) revert TakeNotActive();
        if (exitMarketCap == 0) revert InvalidMarketCap();
        
        uint256 currentTime = block.timestamp;
        Status newStatus;
        int256 pnlBasisPoints;
        uint256 stakeReturned;
        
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
            
            if (predictionCorrect) {
                uint256 reward = (take.stakeAmount * rewardMultiplier) / 10000;
                stakeReturned = take.stakeAmount + reward;
            } else {
                uint256 penalty = (take.stakeAmount * penaltyMultiplier) / 10000;
                stakeReturned = take.stakeAmount - penalty;
            }
        } else {
            newStatus = Status.EXPIRED;
            pnlBasisPoints = 0;
            uint256 earlyPenalty = (take.stakeAmount * 500) / 10000;
            stakeReturned = take.stakeAmount - earlyPenalty;
        }
        
        take.exitMarketCap = exitMarketCap;
        take.settledAt = currentTime;
        take.status = newStatus;
        take.pnlBasisPoints = pnlBasisPoints;
        
        UserStats storage stats = userStats[take.fid];
        stats.settledTakes++;
        stats.totalStaked -= take.stakeAmount;
        if (newStatus == Status.WON) stats.wonTakes++;
        if (newStatus != Status.EXPIRED) stats.totalPnlBasisPoints += pnlBasisPoints;
        
        totalActiveTakes--;
        
        if (stakeReturned > 0) {
            (bool success, ) = payable(msg.sender).call{value: stakeReturned}("");
            if (!success) revert TransferFailed();
        }
        
        emit TakeSettled(takeId, take.fid, newStatus, exitMarketCap, pnlBasisPoints, stakeReturned);
    }
    
    /**
     * @notice Get user's recent takes
     */
    function getUserRecentTakes(uint256 fid, uint256 limit) external view returns (Take[] memory) {
        uint256[] memory userTakeIds = userTakes[fid];
        uint256 count = userTakeIds.length > limit ? limit : userTakeIds.length;
        
        Take[] memory recentTakes = new Take[](count);
        for (uint256 i = 0; i < count; i++) {
            uint256 takeIndex = userTakeIds.length - 1 - i;
            recentTakes[i] = takes[userTakeIds[takeIndex]];
        }
        
        return recentTakes;
    }
    
    // Basic getters
    function getTake(uint256 takeId) external view returns (Take memory) {
        return takes[takeId];
    }
    
    function getUserTakes(uint256 fid) external view returns (uint256[] memory) {
        return userTakes[fid];
    }
    
    function getUserStats(uint256 fid) external view returns (UserStats memory) {
        return userStats[fid];
    }
    
    receive() external payable {}
}