// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title Project Lighthouse V6 - Memetic Signal Protocol with NFT Access Control
 * @notice A signal prediction system with NFT-based access control and daily limits
 * @dev This version combines NFT membership with signal predictions:
 *      - Limited to 8888 total accounts (NFT collection)
 *      - Each NFT holder can make up to 3 signals per day
 *      - All signals have a fixed 24-hour prediction window
 *      - Simple UP/DOWN market cap predictions
 *      - Owner can ban users and settle predictions
 */
contract ProjectLighthouseV6 is ERC721, Ownable, ReentrancyGuard {
    
    /**
     * @notice Prediction direction for market cap movement
     */
    enum Direction { UP, DOWN }
    
    /**
     * @notice Signal status for tracking lifecycle
     */
    enum Status { ACTIVE, WON, LOST, EXPIRED }
    
    /**
     * @notice User profile data structure for lighthouse members
     * @param fid Farcaster ID - unique identifier from the Farcaster social protocol
     * @param username Display username for the lighthouse member
     * @param pfpUrl Profile picture URL for visual identity
     * @param owner Wallet address that controls this lighthouse identity
     * @param createdAt Timestamp when the member joined the lighthouse
     * @param isActive Whether the lighthouse identity is currently active
     */
    struct LighthouseProfile {
        uint256 fid;
        string username;
        string pfpUrl;
        address owner;
        uint256 createdAt;
        bool isActive;
    }
    
    /**
     * @notice Signal prediction data structure
     * @param signalId Unique identifier for the signal
     * @param fid Farcaster ID of the user making the prediction
     * @param token Contract address of the token being predicted
     * @param imageUrl Custom image URL for the signal (token logo, meme, or AI-generated)
     * @param direction User's prediction - UP (bullish) or DOWN (bearish)
     * @param entryMarketCap Token market cap when prediction was made (in USD, scaled by 1e18)
     * @param exitMarketCap Token market cap when prediction was settled (in USD, scaled by 1e18)
     * @param createdAt Block timestamp when the prediction was made
     * @param expiresAt Block timestamp when the prediction expires (createdAt + 24 hours)
     * @param settledAt Block timestamp when the prediction was resolved (0 if not settled)
     * @param status Current status of the prediction
     */
    struct Signal {
        uint256 signalId;
        uint256 fid;
        address token;
        string imageUrl;
        Direction direction;
        uint256 entryMarketCap;
        uint256 exitMarketCap;
        uint256 createdAt;
        uint256 expiresAt;
        uint256 settledAt;
        Status status;
    }
    
    // Constants
    uint256 public constant MAX_ACCOUNTS = 8888;              // Maximum NFT collection size
    uint256 public constant DAILY_SIGNAL_LIMIT = 3;          // Maximum signals per day per user
    uint256 public constant SIGNAL_DURATION = 24 hours;      // Fixed 24-hour prediction window
    
    // Core lighthouse member storage
    mapping(uint256 => LighthouseProfile) public profiles;    // fid => profile
    mapping(address => uint256) public walletToFid;           // wallet => fid
    mapping(uint256 => bool) public fidExists;               // fid => exists
    mapping(string => bool) public usernameExists;           // username => exists
    
    // Signal prediction storage
    mapping(uint256 => Signal) public signals;               // signalId => signal
    mapping(uint256 => uint256[]) public userSignals;        // fid => array of signalIds
    mapping(address => uint256[]) public tokenSignals;       // token => array of signalIds
    mapping(uint256 => mapping(uint256 => uint256)) public dailySignalCount; // fid => day => count
    
    // Statistics
    uint256 public totalMembers;
    uint256 public nextTokenId = 1;
    uint256 public nextSignalId = 1;
    uint256 public totalSignals;
    uint256 public totalActiveSignals;
    
    /**
     * @notice Emitted when a new member joins the lighthouse
     */
    event LighthouseMemberJoined(
        uint256 indexed fid,
        address indexed owner,
        string username,
        string pfpUrl,
        uint256 tokenId,
        uint256 timestamp
    );
    
    /**
     * @notice Emitted when a lighthouse profile is updated
     */
    event LighthouseProfileUpdated(
        uint256 indexed fid,
        string newUsername,
        string newPfpUrl,
        uint256 timestamp
    );
    
    /**
     * @notice Emitted when a lighthouse member goes dark (deactivates)
     */
    event LighthouseMemberWentDark(
        uint256 indexed fid,
        address indexed owner,
        uint256 timestamp
    );

    /**
     * @notice Emitted when a lighthouse member is banned
     */
    event LighthouseMemerBanned(
        uint256 indexed fid,
        address indexed owner,
        uint256 timestamp
    );
    
    /**
     * @notice Emitted when a user creates a new signal
     */
    event SignalCreated(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed token,
        string imageUrl,
        Direction direction,
        uint256 entryMarketCap,
        uint256 expiresAt,
        uint256 timestamp
    );
    
    /**
     * @notice Emitted when a signal is settled
     */
    event SignalSettled(
        uint256 indexed signalId,
        uint256 indexed fid,
        address indexed token,
        Status status,
        uint256 exitMarketCap,
        uint256 settledAt
    );
    
    // Lighthouse access control errors
    error InvalidFid();
    error InvalidUsername();
    error InvalidPfpUrl();
    error FidAlreadyExists();
    error UsernameAlreadyExists();
    error ProfileNotFound();
    error NotProfileOwner();
    error ProfileNotActive();
    error WalletAlreadyHasProfile();
    error MemberBanned();
    error MaxAccountsReached();
    
    // Signal-related errors
    error InvalidToken();
    error InvalidMarketCap();
    error InvalidImageUrl();
    error NotNFTHolder();
    error DailyLimitExceeded();
    error SignalNotFound();
    error SignalNotActive();
    error SignalNotExpired();
    
    /**
     * @notice Initialize Project Lighthouse V6
     */
    constructor() ERC721("Project Lighthouse V6 Ticket", "PLV6") Ownable(msg.sender) {
        // The lighthouse is operational
    }
    
    /**
     * @notice Create an account and join the lighthouse
     * @param fid Farcaster ID of the new member
     * @param pfpUrl Profile picture URL for identity verification  
     * @param username Display username for lighthouse communications
     * @dev Mints an ERC721 lighthouse ticket to the caller's wallet
     */
    function createAccount(
        uint256 fid,
        string calldata pfpUrl,
        string calldata username
    ) external nonReentrant {
        // Lighthouse entry validation protocols
        if (fid == 0) revert InvalidFid();
        if (bytes(username).length == 0) revert InvalidUsername();
        if (bytes(pfpUrl).length == 0) revert InvalidPfpUrl();
        
        // Check collection limit
        if (totalMembers >= MAX_ACCOUNTS) revert MaxAccountsReached();
        
        // Prevent lighthouse infiltration attempts
        if (fidExists[fid]) revert FidAlreadyExists();
        if (usernameExists[username]) revert UsernameAlreadyExists();
        if (walletToFid[msg.sender] != 0) revert WalletAlreadyHasProfile();
        
        uint256 currentTime = block.timestamp;
        uint256 tokenId = nextTokenId;
        
        // Create lighthouse member profile
        profiles[fid] = LighthouseProfile({
            fid: fid,
            username: username,
            pfpUrl: pfpUrl,
            owner: msg.sender,
            createdAt: currentTime,
            isActive: true
        });
        
        // Update lighthouse member registry
        fidExists[fid] = true;
        usernameExists[username] = true;
        walletToFid[msg.sender] = fid;
        
        // Update lighthouse statistics
        totalMembers++;
        nextTokenId++;
        
        // Issue lighthouse access ticket
        _mint(msg.sender, tokenId);
        
        emit LighthouseMemberJoined(
            fid,
            msg.sender,
            username,
            pfpUrl,
            tokenId,
            currentTime
        );
    }
    
    /**
     * @notice Update lighthouse profile information
     * @param newUsername New username (empty to keep current)
     * @param newPfpUrl New profile picture URL (empty to keep current)
     */
    function updateProfile(
        string calldata newUsername,
        string calldata newPfpUrl
    ) external {
        uint256 fid = walletToFid[msg.sender];
        if (fid == 0) revert ProfileNotFound();
        
        LighthouseProfile storage profile = profiles[fid];
        if (profile.owner != msg.sender) revert NotProfileOwner();
        if (!profile.isActive) revert ProfileNotActive();
        
        // Update username if provided and available
        if (bytes(newUsername).length > 0) {
            if (usernameExists[newUsername] && keccak256(bytes(newUsername)) != keccak256(bytes(profile.username))) {
                revert UsernameAlreadyExists();
            }
            // Release old username
            usernameExists[profile.username] = false;
            // Claim new username
            profile.username = newUsername;
            usernameExists[newUsername] = true;
        }
        
        // Update profile picture if provided
        if (bytes(newPfpUrl).length > 0) {
            profile.pfpUrl = newPfpUrl;
        }
        
        emit LighthouseProfileUpdated(
            fid,
            profile.username,
            profile.pfpUrl,
            block.timestamp
        );
    }
    
    /**
     * @notice Go dark (deactivate lighthouse membership)
     * @dev Members can temporarily go dark while retaining their ticket
     */
    function goLightsDark() external {
        uint256 fid = walletToFid[msg.sender];
        if (fid == 0) revert ProfileNotFound();
        
        LighthouseProfile storage profile = profiles[fid];
        if (profile.owner != msg.sender) revert NotProfileOwner();
        if (!profile.isActive) revert ProfileNotActive();
        
        // Member goes dark
        profile.isActive = false;
        
        emit LighthouseMemberWentDark(fid, msg.sender, block.timestamp);
    }

    /**
     * @notice Ban a lighthouse member
     * @param fid Farcaster ID of the member to ban
     */
    function banMember(uint256 fid) external onlyOwner {
        profiles[fid].isActive = false;
        emit LighthouseMemerBanned(fid, msg.sender, block.timestamp);
    }
    
    /**
     * @notice Create a signal prediction (requires NFT ownership)
     * @param token Contract address of the token being predicted
     * @param imageUrl Custom image URL for the signal (token logo, meme, or AI-generated)
     * @param direction Prediction direction (UP or DOWN)
     * @param marketCapUSD Current token market cap in USD (scaled by 1e18)
     */
    function signal(
        address token,
        string calldata imageUrl,
        Direction direction,
        uint256 marketCapUSD
    ) external nonReentrant {
        uint256 fid = walletToFid[msg.sender];
        
        // Validation checks
        if (fid == 0) revert ProfileNotFound();
        if (balanceOf(msg.sender) == 0) revert NotNFTHolder();
        if (!profiles[fid].isActive) revert ProfileNotActive();
        if (token == address(0)) revert InvalidToken();
        if (marketCapUSD == 0) revert InvalidMarketCap();
        if (bytes(imageUrl).length == 0) revert InvalidImageUrl();
        
        // Check daily signal limit
        uint256 today = block.timestamp / 1 days;
        if (dailySignalCount[fid][today] >= DAILY_SIGNAL_LIMIT) revert DailyLimitExceeded();
        
        uint256 currentTime = block.timestamp;
        uint256 expiresAt = currentTime + SIGNAL_DURATION;
        
        // Create signal
        signals[nextSignalId] = Signal({
            signalId: nextSignalId,
            fid: fid,
            token: token,
            imageUrl: imageUrl,
            direction: direction,
            entryMarketCap: marketCapUSD,
            exitMarketCap: 0,
            createdAt: currentTime,
            expiresAt: expiresAt,
            settledAt: 0,
            status: Status.ACTIVE
        });
        
        // Update mappings and counters
        userSignals[fid].push(nextSignalId);
        tokenSignals[token].push(nextSignalId);
        dailySignalCount[fid][today]++;
        totalSignals++;
        totalActiveSignals++;
        
        emit SignalCreated(
            nextSignalId,
            fid,
            token,
            imageUrl,
            direction,
            marketCapUSD,
            expiresAt,
            currentTime
        );
        
        nextSignalId++;
    }
    
    /**
     * @notice Settle a signal with final market cap (owner only)
     * @param signalId The signal to settle
     * @param exitMarketCap Final token market cap for settlement (in USD, scaled by 1e18)
     */
    function settleSignal(uint256 signalId, uint256 exitMarketCap) external onlyOwner {
        Signal storage signalData = signals[signalId];
        
        if (signalData.fid == 0) revert SignalNotFound();
        if (signalData.status != Status.ACTIVE) revert SignalNotActive();
        if (exitMarketCap == 0) revert InvalidMarketCap();
        
        uint256 currentTime = block.timestamp;
        
        // Determine outcome based on direction and market cap movement
        Status newStatus;
        if (currentTime >= signalData.expiresAt) {
            // Signal expired, calculate win/loss
            bool marketCapWentUp = exitMarketCap > signalData.entryMarketCap;
            bool predictionCorrect = (signalData.direction == Direction.UP && marketCapWentUp) ||
                                   (signalData.direction == Direction.DOWN && !marketCapWentUp);
            
            newStatus = predictionCorrect ? Status.WON : Status.LOST;
        } else {
            // Signal settled early - mark as expired
            newStatus = Status.EXPIRED;
        }
        
        // Update signal
        signalData.exitMarketCap = exitMarketCap;
        signalData.settledAt = currentTime;
        signalData.status = newStatus;
        
        // Update counters
        totalActiveSignals--;
        
        emit SignalSettled(
            signalId,
            signalData.fid,
            signalData.token,
            newStatus,
            exitMarketCap,
            currentTime
        );
    }
    
    /**
     * @notice Get signal by ID
     */
    function getSignal(uint256 signalId) external view returns (Signal memory) {
        if (signals[signalId].fid == 0) revert SignalNotFound();
        return signals[signalId];
    }
    
    /**
     * @notice Get user's signals
     */
    function getUserSignals(uint256 fid) external view returns (uint256[] memory) {
        return userSignals[fid];
    }
    
    /**
     * @notice Get user's daily signal count for today
     */
    function getUserDailySignalCount(uint256 fid) external view returns (uint256) {
        uint256 today = block.timestamp / 1 days;
        return dailySignalCount[fid][today];
    }
    
    /**
     * @notice Get remaining daily signals for user
     */
    function getRemainingDailySignals(uint256 fid) external view returns (uint256) {
        uint256 today = block.timestamp / 1 days;
        uint256 used = dailySignalCount[fid][today];
        return used >= DAILY_SIGNAL_LIMIT ? 0 : DAILY_SIGNAL_LIMIT - used;
    }
    
    /**
     * @notice Get lighthouse member profile by FID
     * @param fid Farcaster ID to look up
     * @return LighthouseProfile struct with member data
     */
    function getProfile(uint256 fid) external view returns (LighthouseProfile memory) {
        if (!fidExists[fid]) revert ProfileNotFound();
        return profiles[fid];
    }
    
    /**
     * @notice Get lighthouse member profile by wallet address
     * @param wallet Wallet address to look up
     * @return LighthouseProfile struct with member data
     */
    function getProfileByWallet(address wallet) external view returns (LighthouseProfile memory) {
        uint256 fid = walletToFid[wallet];
        if (fid == 0) revert ProfileNotFound();
        return profiles[fid];
    }
    
    /**
     * @notice Check if a FID is already registered in the lighthouse
     * @param fid Farcaster ID to check
     * @return bool indicating if the FID exists
     */
    function isFidTaken(uint256 fid) external view returns (bool) {
        return fidExists[fid];
    }
    
    /**
     * @notice Check if a username is already claimed in the lighthouse
     * @param username Username to check
     * @return bool indicating if the username exists
     */
    function isUsernameTaken(string calldata username) external view returns (bool) {
        return usernameExists[username];
    }
    
    /**
     * @notice Get the FID associated with a wallet address
     * @param wallet Wallet address to look up
     * @return uint256 FID (0 if no lighthouse membership exists)
     */
    function getFidByWallet(address wallet) external view returns (uint256) {
        return walletToFid[wallet];
    }
    
    /**
     * @notice Get lighthouse operational statistics
     * @return _totalMembers Total lighthouse members
     * @return _activeMembers Currently active lighthouse members
     */
    function getLighthouseStats() external view returns (
        uint256 _totalMembers,
        uint256 _activeMembers
    ) {
        // In production, you'd maintain an activeMembers counter for efficiency
        return (totalMembers, totalMembers); // Simplified for now
    }
    
    /**
     * @notice Override tokenURI to provide lighthouse ticket metadata
     * @param tokenId Token ID to get URI for
     * @return string JSON metadata URI
     */
    function tokenURI(uint256 tokenId) public view virtual override returns (string memory) {
        _requireOwned(tokenId);
        
        // Simplified metadata for lighthouse tickets
        return string(abi.encodePacked(
            "data:application/json,",
            '{"name":"Project Lighthouse V6 Ticket #',
            _toString(tokenId),
            '","description":"Access ticket for Project Lighthouse - Memetic Signal Protocol"}'
        ));
    }
    
    /**
     * @notice Convert uint256 to string
     * @param value Number to convert
     * @return string representation
     */
    function _toString(uint256 value) internal pure returns (string memory) {
        if (value == 0) return "0";
        
        uint256 temp = value;
        uint256 digits;
        while (temp != 0) {
            digits++;
            temp /= 10;
        }
        
        bytes memory buffer = new bytes(digits);
        while (value != 0) {
            digits -= 1;
            buffer[digits] = bytes1(uint8(48 + uint256(value % 10)));
            value /= 10;
        }
        
        return string(buffer);
    }

    /**
     * @notice Get the total number of lighthouse members
     * @return uint256 Total number of lighthouse members
     */
    function getTotalMembers() external view returns (uint256) {
        return totalMembers;
    }


    
}