// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title Project Lighthouse - Signal Staking Contract v1
 * @notice A simple contract for staking tokens behind predictions
 * @dev Users stake JBM tokens for a time period, then claim them back after expiration
 */
contract ProjectLighthouseV1 is Ownable, ReentrancyGuard {
    
    // The token being staked (Jungle Bay Memes)
    IERC20 public immutable JBM_TOKEN;
    
    /**
     * @notice Types of predictions users can make
     * @dev BULLISH = price goes up, BEARISH = price goes down, PRICE_TARGET = specific price
     */
    enum PredictionType { BULLISH, BEARISH, PRICE_TARGET }
    
    /**
     * @notice Available time horizons for predictions
     * @dev Mapped to seconds: 24h, 1w, 1m, 3m
     */
    enum TimeHorizon { 
        TWENTY_FOUR_HOURS,  // 86400 seconds (24 * 60 * 60)
        ONE_WEEK,           // 604800 seconds (7 * 24 * 60 * 60)
        ONE_MONTH,          // 2592000 seconds (30 * 24 * 60 * 60)
        THREE_MONTHS        // 7776000 seconds (90 * 24 * 60 * 60)
    }
    
    /**
     * @notice Status of a signal throughout its lifecycle
     * @dev ACTIVE = ongoing, WON/LOST = resolved by owner, CLAIMED = stake withdrawn
     */
    enum SignalStatus { ACTIVE, WON, LOST, CLAIMED }
    
    /**
     * @notice Core data structure for a prediction signal
     * @param user Address that created the signal
     * @param targetToken Token being predicted on (e.g., WETH, USDC)
     * @param predictionType Type of prediction (bullish/bearish/price target)
     * @param targetPrice Specific price target (only for PRICE_TARGET type)
     * @param stakeAmount Amount of JBM tokens staked
     * @param timeHorizon How long the prediction lasts
     * @param createdAt Block timestamp when signal was created
     * @param expiresAt Block timestamp when signal expires
     * @param status Current status of the signal
     * @param entryPrice Token price when signal was made (set by owner)
     */
    struct Signal {
        address user;
        address targetToken;
        PredictionType predictionType;
        uint256 targetPrice;
        uint256 stakeAmount;
        TimeHorizon timeHorizon;
        uint256 createdAt;
        uint256 expiresAt;
        SignalStatus status;
        uint256 entryPrice;
    }
    
    // Storage mappings
    mapping(uint256 => Signal) public signals;           // signalId => Signal data
    mapping(address => uint256[]) public userSignals;    // user => array of signalIds
    
    // Contract state
    uint256 public nextSignalId = 1;                     // Auto-incrementing signal ID
    uint256 public totalStaked;                          // Total JBM tokens locked in contract
    
    /**
     * @notice Emitted when a new signal is created
     * @param signalId Unique identifier for the signal
     * @param user Address that created the signal
     * @param targetToken Token being predicted on
     * @param predictionType Type of prediction made
     * @param stakeAmount Amount of JBM staked
     * @param timeHorizon Duration of the prediction
     */
    event SignalCreated(
        uint256 indexed signalId,
        address indexed user,
        address indexed targetToken,
        PredictionType predictionType,
        uint256 stakeAmount,
        TimeHorizon timeHorizon
    );
    
    /**
     * @notice Emitted when owner resolves a signal as won/lost
     * @param signalId The signal being resolved
     * @param status New status (WON or LOST)
     */
    event SignalResolved(
        uint256 indexed signalId,
        SignalStatus status
    );
    
    /**
     * @notice Emitted when user claims their stake back
     * @param signalId The signal being claimed
     * @param user Address claiming the stake
     * @param amount Amount of JBM tokens returned
     */
    event StakeClaimed(
        uint256 indexed signalId,
        address indexed user,
        uint256 amount
    );
    
    // Custom errors for gas-efficient reverts
    error InvalidStakeAmount();        // Stake amount is zero
    error SignalNotFound();           // Signal ID doesn't exist
    error SignalNotExpired();         // Trying to claim before expiration
    error SignalAlreadyResolved();    // Signal already marked won/lost
    error SignalAlreadyClaimed();     // Stake already withdrawn
    error NotSignalOwner();          // Only signal creator can claim
    error TransferFailed();          // JBM token transfer failed
    
    /**
     * @notice Contract constructor
     * @param _jbmToken Address of the JBM token contract
     * @dev Sets the deployer as owner and stores JBM token reference
     */
    constructor(address _jbmToken) Ownable(msg.sender) {
        JBM_TOKEN = IERC20(_jbmToken);
    }
    
    /**
     * @notice Create a new prediction signal with staked tokens
     * @param targetToken Address of token being predicted on
     * @param predictionType Type of prediction (0=bullish, 1=bearish, 2=price_target)
     * @param targetPrice Specific price target (use 0 for non-price-target predictions)
     * @param stakeAmount Amount of JBM tokens to stake (must be > 0)
     * @param timeHorizon Duration of prediction (0=24h, 1=1w, 2=1m, 3=3m)
     * @dev User must approve this contract to spend their JBM tokens first
     */
    function createSignal(
        address targetToken,
        PredictionType predictionType,
        uint256 targetPrice,
        uint256 stakeAmount,
        TimeHorizon timeHorizon
    ) external nonReentrant {
        // Validation
        if (stakeAmount == 0) revert InvalidStakeAmount();
        
        // Transfer JBM tokens from user to this contract
        // Note: User must have called JBM_TOKEN.approve(thisContract, stakeAmount) first
        bool success = JBM_TOKEN.transferFrom(msg.sender, address(this), stakeAmount);
        if (!success) revert TransferFailed();
        
        // Calculate when this prediction expires
        uint256 duration = getTimeHorizonDuration(timeHorizon);
        uint256 expiresAt = block.timestamp + duration;
        
        // Create and store the signal
        Signal storage signal = signals[nextSignalId];
        signal.user = msg.sender;
        signal.targetToken = targetToken;
        signal.predictionType = predictionType;
        signal.targetPrice = targetPrice;
        signal.stakeAmount = stakeAmount;
        signal.timeHorizon = timeHorizon;
        signal.createdAt = block.timestamp;
        signal.expiresAt = expiresAt;
        signal.status = SignalStatus.ACTIVE;
        // entryPrice is set separately by owner via setEntryPrice()
        
        // Update user's signal list and total staked amount
        userSignals[msg.sender].push(nextSignalId);
        totalStaked += stakeAmount;
        
        // Emit event for frontend/indexers to track
        emit SignalCreated(
            nextSignalId,
            msg.sender,
            targetToken,
            predictionType,
            stakeAmount,
            timeHorizon
        );
        
        // Increment for next signal
        nextSignalId++;
    }
    
    /**
     * @notice Claim back staked tokens after prediction expires
     * @param signalId ID of the signal to claim
     * @dev Can only be called by signal creator after expiration time
     */
    function claimStake(uint256 signalId) external nonReentrant {
        Signal storage signal = signals[signalId];
        
        // Validation checks
        if (signal.user == address(0)) revert SignalNotFound();
        if (signal.user != msg.sender) revert NotSignalOwner();
        if (block.timestamp < signal.expiresAt) revert SignalNotExpired();
        if (signal.status == SignalStatus.CLAIMED) revert SignalAlreadyClaimed();
        
        // Update state before external call (checks-effects-interactions pattern)
        signal.status = SignalStatus.CLAIMED;
        totalStaked -= signal.stakeAmount;
        
        // Return the original stake amount to user
        bool success = JBM_TOKEN.transfer(msg.sender, signal.stakeAmount);
        if (!success) revert TransferFailed();
        
        emit StakeClaimed(signalId, msg.sender, signal.stakeAmount);
    }
    
    /**
     * @notice Mark a signal as won or lost (owner only)
     * @param signalId ID of signal to resolve
     * @param status New status (must be WON or LOST)
     * @dev Used by cron job to track prediction performance for MFS scoring
     */
    function resolveSignal(uint256 signalId, SignalStatus status) external onlyOwner {
        Signal storage signal = signals[signalId];
        
        // Validation
        if (signal.user == address(0)) revert SignalNotFound();
        if (signal.status != SignalStatus.ACTIVE) revert SignalAlreadyResolved();
        if (status != SignalStatus.WON && status != SignalStatus.LOST) revert();
        
        // Update signal status
        signal.status = status;
        
        emit SignalResolved(signalId, status);
    }
    
    /**
     * @notice Set the entry price for a signal (owner only)
     * @param signalId ID of signal to update
     * @param entryPrice Token price when signal was created
     * @dev Called by backend after signal creation to store price data
     */
    function setEntryPrice(uint256 signalId, uint256 entryPrice) external onlyOwner {
        Signal storage signal = signals[signalId];
        if (signal.user == address(0)) revert SignalNotFound();
        
        signal.entryPrice = entryPrice;
    }
    
    // VIEW FUNCTIONS - Read-only functions for querying data
    
    /**
     * @notice Get complete signal data
     * @param signalId ID of signal to retrieve
     * @return Signal struct with all signal data
     */
    function getSignal(uint256 signalId) external view returns (Signal memory) {
        return signals[signalId];
    }
    
    /**
     * @notice Get all signal IDs created by a user
     * @param user Address to query
     * @return Array of signal IDs
     */
    function getUserSignals(address user) external view returns (uint256[] memory) {
        return userSignals[user];
    }
    
    /**
     * @notice Get count of signals created by a user
     * @param user Address to query
     * @return Number of signals created
     */
    function getUserSignalCount(address user) external view returns (uint256) {
        return userSignals[user].length;
    }
    
    /**
     * @notice Convert TimeHorizon enum to seconds
     * @param horizon TimeHorizon enum value
     * @return Duration in seconds
     */
    function getTimeHorizonDuration(TimeHorizon horizon) public pure returns (uint256) {
        if (horizon == TimeHorizon.TWENTY_FOUR_HOURS) return 86400;     // 24 hours
        if (horizon == TimeHorizon.ONE_WEEK) return 604800;           // 7 days
        if (horizon == TimeHorizon.ONE_MONTH) return 2592000;         // 30 days
        if (horizon == TimeHorizon.THREE_MONTHS) return 7776000;      // 90 days
        return 86400; // Default to 24 hours if invalid input
    }
    
    /**
     * @notice Check if a signal has expired
     * @param signalId ID of signal to check
     * @return true if current time >= expiration time
     */
    function isSignalExpired(uint256 signalId) external view returns (bool) {
        Signal memory signal = signals[signalId];
        return block.timestamp >= signal.expiresAt;
    }
    
    /**
     * @notice Check if a stake can be claimed
     * @param signalId ID of signal to check
     * @return true if signal exists, is expired, and hasn't been claimed yet
     */
    function canClaimStake(uint256 signalId) external view returns (bool) {
        Signal memory signal = signals[signalId];
        return signal.user != address(0) && 
               block.timestamp >= signal.expiresAt && 
               signal.status != SignalStatus.CLAIMED;
    }
}