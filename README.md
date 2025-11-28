# Memetic Signal Protocol - Smart Contracts

## What is the Memetic Signal Protocol?

The **Memetic Signal Protocol (MSP)** is a revolutionary reputation system for cryptocurrency prediction makers in the world of meme coins and emerging tokens. Think of it as a transparent, permanent scorecard that tracks how accurate people are at predicting whether cryptocurrency prices will go UP or DOWN.

### The Problem We're Solving

In the fast-moving world of meme coins and new cryptocurrencies, thousands of people on social media claim they can predict which tokens will moon =€ or crash =É. But how do you know who actually knows what they're talking about? Most predictions disappear into the endless scroll of social media, with no way to track who was right or wrong over time.

### Our Solution

The Memetic Signal Protocol creates a **permanent, transparent record** of every prediction made, stored forever on the blockchain where no one can delete or modify it. Every time someone makes a prediction, it gets locked into history, and we track their accuracy over time using our **Memetic Footprint Score (MFS)**.

## How It Works (Simple Version)

### For Everyday Users

1. **Connect Your Wallet**: Link your crypto wallet to your Farcaster social identity
2. **Make Daily Predictions**: Each day, you can predict if a cryptocurrency will go UP or DOWN
3. **Set Your Timeline**: Choose how long your prediction lasts (1 day to 1 year)
4. **Build Your Reputation**: Get scored based on accuracy - correct predictions boost your MFS, wrong ones lower it
5. **Prove Your Skills**: Your track record is permanent and public, building real credibility over time

### The Smart Scoring System

Our **Memetic Footprint Score (MFS)** isn't just about being right or wrong - it rewards **skill and timing**:

- **Short-term predictions get full rewards** (1-day predictions = 100% scoring)
- **Medium-term predictions get good rewards** (1-week predictions = 59% scoring)  
- **Long-term predictions get smaller rewards** (1-month predictions = 8% scoring)

This design encourages people to make accurate, timely calls rather than just lucky long-shot guesses.

### Example Scenarios

**Scenario 1 - The Day Trader** <¯
- Sarah predicts PEPE will go UP in the next 24 hours
- PEPE goes from $100M to $150M market cap (+50%)
- Sarah gets **+500 MFS points** (full reward for accurate short-term call)

**Scenario 2 - The Long-term Holder** =È
- Mike predicts ETH will go UP over the next 30 days
- ETH doubles in value (+100%) 
- Mike gets **+82 MFS points** (reduced reward due to longer timeframe)

**Scenario 3 - The Wrong Call** =É
- Alex predicts DOGE will go DOWN in 7 days
- DOGE actually goes UP by 25%
- Alex gets **-148 MFS points** (penalty for wrong prediction)

## The Technology Behind It

### Smart Contracts (The Brain)

This repository contains the **smart contracts** - think of these as the automated rules that run on the Ethereum blockchain. They:

- Store every prediction permanently and transparently
- Calculate scores automatically when predictions expire
- Prevent cheating, editing, or deleting predictions
- Handle user authorization and daily limits
- Manage the entire scoring system

### What's NOT in This Repository

This repository contains **only the blockchain backend**. The user-facing parts exist elsewhere:

- **Farcaster Miniapp**: The mobile/web interface users interact with
- **Backend Services**: APIs that connect the app to the blockchain
- **Data Processing**: Systems that fetch real cryptocurrency prices
- **User Interface**: The actual screens and buttons users see

Think of this repository as the **engine** of a car - essential for everything to work, but you need the steering wheel, seats, and dashboard (the frontend) to actually drive it.

## System Evolution - Our Journey

We didn't get here overnight! The protocol evolved through **19 different versions**, each solving different problems:

### Early Versions (V1-V3): The Staking Era
- **The Idea**: Users had to "put their money where their mouth is" by staking JBM tokens
- **The Problem**: Too complicated and risky for everyday users
- **The Learning**: Reputation matters more than financial stakes

### Middle Versions (V4-V9): The Social Layer  
- **The Idea**: Connect predictions to Farcaster social identities
- **The Innovation**: Make predictions social and trackable
- **The Challenge**: Still too complex with too many features

### Recent Versions (V10-V18): The Daily Game
- **The Idea**: One prediction per day with fun session mechanics
- **The Features**: 88-second windows, retry tokens, multi-token predictions
- **The Realization**: Simpler is better

### Final Version (V19-MSP): The Minimal Viable Protocol
- **The Solution**: Strip down to essentials - just predictions and scoring
- **The Result**: Gas-efficient, user-friendly, production-ready
- **The Success**: Ready for mass adoption

## Why This Matters

### For Individual Users
- **Build Real Credibility**: No more "trust me bro" - show your track record
- **Improve Your Skills**: Get objective feedback on your prediction accuracy
- **Social Proof**: Let your MFS score speak for your expertise
- **Accountability**: Can't delete bad calls or claim false victories

### For the Crypto Community
- **Better Information**: Identify who actually knows what they're talking about
- **Reduced Noise**: Focus on signals from proven accurate predictors
- **Market Efficiency**: Better predictions lead to better price discovery
- **Trust Building**: Replace hype with verifiable track records

### For the Meme Coin Ecosystem
- **Quality Signals**: Separate skilled analysis from random guesses
- **Long-term Thinking**: Reward sustainable accuracy over lucky hits
- **Community Building**: Create reputation-based social networks
- **Innovation**: Enable new types of prediction markets and tools

## Technical Specifications

### Key Features
- **Daily Limit**: 1 prediction per user per day (prevents spam)
- **Duration Range**: 1-365 days (flexibility for different strategies)
- **Exponential Decay**: Shorter predictions get higher rewards
- **Social Identity**: Linked to Farcaster for accountability
- **Gas Optimized**: Efficient blockchain operations
- **Permanent Storage**: All predictions stored forever

### Security & Governance
- **Owner Controls**: Contract deployment, user bans, emergency pausing
- **Resolver Authority**: Automated system for calculating scores
- **Backend Signer**: Controls who can participate in the system
- **Upgrade Path**: Designed for future improvements and features

### Mathematical Formula
```
MFS Score = |Price Change %| × 1000 × Correctness × Time Decay

Where:
- Price Change % = How much the token moved up or down
- Correctness = +1 if right, -1 if wrong  
- Time Decay = e^(-0.088 × (days-1))
```

## Getting Started (For Developers)

If you want to understand or contribute to the smart contracts:

1. **Prerequisites**: Install [Foundry](https://getfoundry.sh/) development toolkit
2. **Clone**: `git clone [this-repository]`
3. **Install**: `forge install` to install dependencies  
4. **Compile**: `forge build` to build the contracts
5. **Test**: `forge test` to run the test suite
6. **Deploy**: Follow instructions in `DEPLOY.md`

## Community & Support

This is more than just code - it's a new way to build reputation in the cryptocurrency space. The smart contracts in this repository power a larger ecosystem designed to make crypto predictions more transparent, accountable, and valuable.

### For Users
- Look for the Farcaster miniapp to start making predictions
- Connect your wallet to build your MFS score
- Share your track record to build credibility

### For Developers  
- These contracts provide the foundation for prediction-based applications
- Build tools that integrate with the MFS scoring system
- Create new ways to visualize and use reputation data

### For the Curious
- Explore the contract evolution to see our development journey
- Examine the code to understand how blockchain reputation works
- Study the scoring system to appreciate the mathematical incentives

---

**Built for the memetic economy. Powered by transparent reputation. Secured by blockchain technology.**

*The future of crypto predictions isn't about who talks the loudest - it's about who gets it right.*