# ProjectLighthouseV4 Base Mainnet Deployment Guide

## Prerequisites

1. **Foundry installed** - [Install Foundry](https://getfoundry.sh/)
2. **Base mainnet ETH** - At least 0.01 ETH for deployment
3. **Private key** - Your wallet's private key
4. **BaseScan API key** (optional) - For contract verification

## Environment Setup

Create a `.env` file in the project root:

```bash
# Required: Your wallet private key (without 0x prefix)
PRIVATE_KEY=your_private_key_here

# Optional: Custom RPC URL (defaults to Base mainnet if not set)
RPC_URL=https://mainnet.base.org

# Optional: BaseScan API key for contract verification
# Get one at: https://basescan.org/apis
ETHERSCAN_API_KEY=your_basescan_api_key_here
```

## Deployment Methods

### Method 1: Using the Deployment Script (Recommended)

```bash
# Make the script executable
chmod +x deploy.sh

# Run deployment
./deploy.sh
```

### Method 2: Manual Deployment

```bash
# 1. Set environment variables
export PRIVATE_KEY=your_private_key_here
export RPC_URL=https://mainnet.base.org
export ETHERSCAN_API_KEY=your_api_key_here

# 2. Compile the contract
forge build --force

# 3. Deploy to Base mainnet
forge script script/Deploy.s.sol:DeployScript \
    --fork-url $RPC_URL \
    --broadcast \
    --verify \
    --etherscan-api-key $ETHERSCAN_API_KEY \
    --verifier-url https://api.basescan.org/api
```

### Method 3: Dry Run (Test without broadcasting)

```bash
# Test deployment without actually deploying
forge script script/Deploy.s.sol:DeployScript \
    --fork-url $RPC_URL \
    --dry-run
```

## Post-Deployment Steps

### 1. Save Contract Address

The deployment script will output the contract address. Save it for future use.

### 2. Verify Contract (if automatic verification failed)

```bash
# Manual verification
forge verify-contract \
    CONTRACT_ADDRESS \
    src/ProjectLighthouseV4.sol:ProjectLighthouseV4 \
    --etherscan-api-key $ETHERSCAN_API_KEY \
    --verifier-url https://api.basescan.org/api
```

### 3. Test Contract Functions

#### Check Contract Owner

```bash
cast call CONTRACT_ADDRESS 'owner()' --rpc-url $RPC_URL
```

#### Check Initial Configuration

```bash
# Check staking configuration
cast call CONTRACT_ADDRESS 'minStakeAmount()' --rpc-url $RPC_URL
cast call CONTRACT_ADDRESS 'maxStakeAmount()' --rpc-url $RPC_URL
cast call CONTRACT_ADDRESS 'reputationBondAmount()' --rpc-url $RPC_URL

# Check multipliers
cast call CONTRACT_ADDRESS 'confidenceMultiplier()' --rpc-url $RPC_URL
cast call CONTRACT_ADDRESS 'penaltyMultiplier()' --rpc-url $RPC_URL
cast call CONTRACT_ADDRESS 'rewardMultiplier()' --rpc-url $RPC_URL
```

#### Test Reputation Bond Locking

```bash
# Lock reputation bond (requires 0.1 ETH)
cast send CONTRACT_ADDRESS 'lockReputationBond(uint256)' FID \
    --value 0.1ether \
    --private-key $PRIVATE_KEY \
    --rpc-url $RPC_URL
```

## Contract Configuration

### Default Values

- **Min Stake**: 0.01 ETH
- **Max Stake**: 10 ETH
- **Reputation Bond**: 0.1 ETH
- **Bond Lock Duration**: 30 days
- **Confidence Multiplier**: 1000 basis points (10%)
- **Penalty Multiplier**: 2000 basis points (20%)
- **Reward Multiplier**: 1500 basis points (15%)

### Updating Configuration (Owner Only)

```bash
# Update staking configuration
cast send CONTRACT_ADDRESS 'updateStakingConfig(uint256,uint256,uint256,uint256,uint256,uint256,uint256)' \
    MIN_STAKE MAX_STAKE BOND_AMOUNT LOCK_DURATION CONF_MULT PENALTY_MULT REWARD_MULT \
    --private-key $PRIVATE_KEY \
    --rpc-url $RPC_URL
```

## Security Considerations

1. **Private Key Security**: Never commit your `.env` file to version control
2. **Gas Estimation**: The script automatically estimates gas, but you can set custom limits
3. **Verification**: Always verify your contract on BaseScan after deployment
4. **Testing**: Test on Base Sepolia testnet before mainnet deployment

## Troubleshooting

### Insufficient Balance

```bash
# Check your balance
cast balance YOUR_ADDRESS --rpc-url $RPC_URL
```

### Gas Issues

```bash
# Set custom gas price
export GAS_PRICE=1000000000  # 1 gwei
```

### Verification Failed

```bash
# Manual verification with constructor arguments
forge verify-contract \
    CONTRACT_ADDRESS \
    src/ProjectLighthouseV4.sol:ProjectLighthouseV4 \
    --constructor-args "" \
    --etherscan-api-key $ETHERSCAN_API_KEY \
    --verifier-url https://api.basescan.org/api
```

## Useful Commands

```bash
# Get contract bytecode
cast code CONTRACT_ADDRESS --rpc-url $RPC_URL

# Get contract balance
cast balance CONTRACT_ADDRESS --rpc-url $RPC_URL

# Get deployment transaction
cast tx TX_HASH --rpc-url $RPC_URL

# View contract on BaseScan
open https://basescan.org/address/CONTRACT_ADDRESS
```

## Support

If you encounter issues:

1. Check the Foundry documentation
2. Verify your environment variables
3. Ensure you have sufficient Base ETH
4. Check BaseScan for transaction status
