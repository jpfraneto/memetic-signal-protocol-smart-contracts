// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title Project Lighthouse V2 - Crypto Signal Tracking System
 * @notice A trustless system for recording and tracking cryptocurrency price predictions
 * @dev This contract serves as an immutable ledger for crypto "calls" - predictions about
 *      whether token prices will go UP or DOWN. The goal is to create accountability
 *      for crypto influencers and traders by permanently recording their predictions
 *      on-chain, enabling the calculation of credibility scores based on accuracy.
 *      
 *      The system works as follows:
 *      1. Users make predictions (signals) about token price direction
 *      2. Predictions are stored permanently on-chain with timestamps
 *      3. Off-chain systems track actual price movements to determine accuracy
 *      4. Credibility scores are calculated based on prediction success rates
 *      5. This creates a reputation system for crypto signal providers
 */
contract ProjectLighthouseV2 is Ownable {
    
    /**
     * @notice Prediction direction for token price movement
     * @dev UP means the user predicts the token price will increase
     *      DOWN means the user predicts the token price will decrease
     *      This binary choice keeps predictions simple and unambiguous
     */
    enum Direction { UP, DOWN }
    
    /**
     * @notice Core data structure representing a single price prediction
     * @dev Each signal represents one user's prediction about one token's price direction.
     *      Signals are immutable once created - they cannot be edited or deleted.
     *      This ensures accountability and prevents retroactive manipulation of predictions.
     * 
     * @param fid Farcaster ID - unique identifier from the Farcaster social protocol
     *            This ties predictions to verifiable social media identities
     * @param token Contract address of the ERC-20 token being predicted
     *              Using contract address ensures precision (no confusion between tokens)
     * @param ticker Human-readable token symbol (e.g., "ETH", "USDC", "PEPE")
     *               Stored for convenience and user interface display
     * @param direction User's prediction - UP (bullish) or DOWN (bearish)
     * @param timestamp Block timestamp when the prediction was made
     *                  Used for determining prediction accuracy timeframes
     * @param isActive Whether the signal is still active (not yet resolved)
     * @param isWon Whether the prediction was correct (only meaningful after resolution)
     */
    struct Signal {
        uint256 fid;
        address token;
        string ticker;
        Direction direction;
        uint256 timestamp;
        bool isActive;
        bool isWon;
    }
    
    // Data storage mappings for efficient querying and indexing
    mapping(uint256 => Signal) public signals;           // signalId => complete Signal data
    mapping(uint256 => uint256[]) public userSignals;    // fid => array of signalIds created by user
    mapping(address => uint256[]) public tokenSignals;   // token address => array of signalIds for that token
    
    // Global counters for system metrics
    uint256 public nextSignalId = 1;                      // Auto-incrementing unique identifier for signals
    uint256 public totalSignals;                          // Total number of signals ever created
    
    /**
     * @notice Emitted when a user creates a new price prediction
     * @dev This event is the primary data source for off-chain indexers and analytics systems.
     *      The event data is used to build databases, calculate user performance metrics,
     *      and create user interfaces showing prediction history and accuracy.
     * 
     * @param signalId Unique identifier for this prediction (auto-incrementing)
     * @param fid Farcaster ID of the user making the prediction
     * @param token Contract address of the token being predicted
     * @param ticker Human-readable token symbol for display purposes
     * @param direction The prediction: UP (0) for bullish, DOWN (1) for bearish
     * @param timestamp Block timestamp when the prediction was recorded
     */
    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed token,
        string ticker,
        Direction direction,
        uint256 timestamp
    );
    
    /**
     * @notice Emitted when a signal is resolved (won/lost)
     * @param signalId Signal being resolved
     * @param fid User who made the call
     * @param token Token that was called
     * @param won Whether the prediction was correct
     */
    event SignalResolved(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed token,
        bool won
    );
    
    // Custom error messages for specific failure conditions
    error InvalidFid();           // Farcaster ID cannot be zero (invalid user)
    error InvalidToken();         // Token address cannot be zero address
    error InvalidTicker();        // Token ticker cannot be empty string
    error SignalNotFound();       // Signal ID doesn't exist
    error SignalAlreadyResolved(); // Signal has already been resolved
    error ArrayLengthMismatch();  // Arrays have different lengths
    
    /**
     * @notice Contract constructor - sets up the signal tracking system
     * @dev Initializes the contract with the deployer as the owner.
     *      The owner role is used for administrative functions like resolving
     *      prediction outcomes through automated price-checking systems.
     */
    constructor() Ownable(msg.sender) {}
    
    /**
     * @notice Create a new price prediction (signal) for a cryptocurrency token
     * @dev This is the primary function users call to make predictions. Anyone can create
     *      signals - there are no restrictions or requirements. The function validates
     *      input parameters and stores the prediction permanently on-chain.
     *      
     *      The prediction system is designed to be:
     *      - Simple: Only UP/DOWN predictions (no complex price targets)
     *      - Permanent: Predictions cannot be edited or deleted after creation
     *      - Transparent: All predictions are publicly visible on-chain
     *      - Accountable: Tied to verifiable Farcaster social media identities
     * 
     * @param fid Farcaster ID of the user making the prediction (must be > 0)
     * @param token Contract address of the ERC-20 token being predicted (cannot be zero address)
     * @param ticker Token symbol for display (e.g., "ETH", "USDC") - cannot be empty
     * @param direction Prediction direction: UP (0) for bullish, DOWN (1) for bearish
     */
    function makeCall(
        uint256 fid,
        address token,
        string calldata ticker,
        Direction direction
    ) external {
        // Input validation to ensure data integrity
        if (fid == 0) revert InvalidFid();                    // Farcaster ID must be valid
        if (token == address(0)) revert InvalidToken();       // Must be a real token contract
        if (bytes(ticker).length == 0) revert InvalidTicker(); // Ticker cannot be empty
        
        uint256 currentTime = block.timestamp;
        
        // Create and store the prediction permanently on-chain
        signals[nextSignalId] = Signal({
            fid: fid,
            token: token,
            ticker: ticker,
            direction: direction,
            timestamp: currentTime,
            isActive: true,
            isWon: false
        });
        
        // Update lookup mappings for efficient querying
        userSignals[fid].push(nextSignalId);        // Track all signals by this user
        tokenSignals[token].push(nextSignalId);     // Track all signals for this token
        
        // Update global metrics
        totalSignals++;
        
        // Emit event for off-chain indexers and analytics systems
        emit SignalCreated(
            nextSignalId,
            fid,
            token,
            ticker,
            direction,
            currentTime
        );
        
        nextSignalId++;  // Prepare ID for next signal
    }
    
    /**
     * @notice Record the outcome of a prediction (owner-only administrative function)
     * @dev This function is called by automated systems that monitor token prices
     *      and determine whether predictions were accurate. It does not modify the
     *      original signal data - it only emits an event recording the outcome.
     *      This separation ensures original predictions remain immutable while
     *      allowing outcome tracking for reputation calculations.
     * 
     * @param signalId The ID of the prediction being evaluated
     * @param won True if the prediction was correct, false if incorrect
     */
    function resolveSignal(uint256 signalId, bool won) external onlyOwner {
        Signal storage signal = signals[signalId];
        
        if (signal.fid == 0) revert SignalNotFound();
        if (!signal.isActive) revert SignalAlreadyResolved();
        
        // Update signal
        signal.isActive = false;
        signal.isWon = won;
        
        // Emit resolution event
        emit SignalResolved(signalId, signal.fid, signal.token, won);
    }
    
    /**
     * @notice Efficiently record outcomes for multiple predictions in a single transaction
     * @dev Gas-optimized function for batch processing prediction outcomes.
     *      Used by automated systems that evaluate many predictions simultaneously
     *      to reduce transaction costs and improve system efficiency.
     * 
     * @param signalIds Array of signal IDs to evaluate (must match length of results array)
     * @param results Array of outcomes corresponding to each signal ID (true = won, false = lost)
     */
    function batchResolveSignals(
        uint256[] calldata signalIds,
        bool[] calldata results
    ) external onlyOwner {
        if (signalIds.length != results.length) revert ArrayLengthMismatch();
        
        for (uint256 i = 0; i < signalIds.length; i++) {
            uint256 signalId = signalIds[i];
            Signal storage signal = signals[signalId];
            
            if (signal.fid != 0 && signal.isActive) {
                signal.isActive = false;
                signal.isWon = results[i];
                
                emit SignalResolved(signalId, signal.fid, signal.token, results[i]);
            }
        }
    }
    
    // ========================================================================================
    // VIEW FUNCTIONS - Read-only functions for querying signal data
    // These functions allow external systems to retrieve and analyze prediction data
    // without modifying the blockchain state
    // ========================================================================================
    
    /**
     * @notice Retrieve complete data for a specific prediction
     * @dev Returns all stored information about a signal, including user, token,
     *      prediction direction, and timestamp. Used by user interfaces and
     *      analytics systems to display prediction details.
     * 
     * @param signalId Unique identifier of the signal to retrieve
     * @return Complete Signal struct containing all prediction data
     */
    function getSignal(uint256 signalId) external view returns (Signal memory) {
        return signals[signalId];
    }
    
    /**
     * @notice Get all prediction IDs created by a specific user
     * @dev Returns an array of signal IDs that can be used to retrieve full
     *      prediction data. Useful for building user profile pages and
     *      calculating individual performance metrics.
     * 
     * @param fid Farcaster ID of the user to query
     * @return Array of signal IDs created by this user (chronological order)
     */
    function getUserSignals(uint256 fid) external view returns (uint256[] memory) {
        return userSignals[fid];
    }
    
    /**
     * @notice Get all prediction IDs for a specific token
     * @dev Returns an array of signal IDs for predictions made about a particular
     *      token. Useful for analyzing sentiment and tracking prediction accuracy
     *      for specific cryptocurrencies.
     * 
     * @param token Contract address of the token to query
     * @return Array of signal IDs for predictions about this token
     */
    function getTokenSignals(address token) external view returns (uint256[] memory) {
        return tokenSignals[token];
    }
    
    /**
     * @notice Count total predictions made by a user
     * @dev Simple counter for user activity metrics. Used in user interfaces
     *      to show participation level without loading full prediction arrays.
     * 
     * @param fid Farcaster ID of the user to count
     * @return Number of predictions ever made by this user
     */
    function getUserSignalCount(uint256 fid) external view returns (uint256) {
        return userSignals[fid].length;
    }
    
    /**
     * @notice Check if a prediction exists in the system
     * @dev Validates signal ID by checking if it has been assigned to a user.
     *      Used to prevent errors when querying or referencing signals.
     * 
     * @param signalId Signal ID to verify
     * @return True if signal exists (has been created), false otherwise
     */
    function signalExists(uint256 signalId) external view returns (bool) {
        return signals[signalId].fid != 0;
    }
    
    /**
     * @notice Retrieve a subset of user's predictions with pagination
     * @dev Efficiently loads partial prediction history for users with many signals.
     *      Prevents gas issues and improves performance when displaying large datasets
     *      in user interfaces. Returns full Signal structs, not just IDs.
     * 
     * @param fid Farcaster ID of the user to query
     * @param offset Starting index in the user's signal array (0-based)
     * @param limit Maximum number of signals to return
     * @return Array of Signal structs containing complete prediction data
     */
    function getUserSignalsPaginated(
        uint256 fid,
        uint256 offset,
        uint256 limit
    ) external view returns (Signal[] memory) {
        uint256[] memory userSignalIds = userSignals[fid];
        
        if (offset >= userSignalIds.length) {
            return new Signal[](0);
        }
        
        uint256 end = offset + limit;
        if (end > userSignalIds.length) {
            end = userSignalIds.length;
        }
        
        Signal[] memory result = new Signal[](end - offset);
        for (uint256 i = offset; i < end; i++) {
            result[i - offset] = signals[userSignalIds[i]];
        }
        
        return result;
    }
    
    /**
     * @notice Retrieve the most recent predictions across all users
     * @dev Returns the latest signals in reverse chronological order (newest first).
     *      Used for building activity feeds and showing recent system activity.
     *      Implements pagination to handle large datasets efficiently.
     * 
     * @param offset Number of recent signals to skip (0 = start with newest)
     * @param limit Maximum number of signals to return
     * @return Array of Signal structs with the most recent predictions
     */
    function getRecentSignals(
        uint256 offset,
        uint256 limit
    ) external view returns (Signal[] memory) {
        uint256 totalExistingSignals = nextSignalId - 1;
        
        if (offset >= totalExistingSignals) {
            return new Signal[](0);
        }
        
        uint256 start = totalExistingSignals - offset;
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
}