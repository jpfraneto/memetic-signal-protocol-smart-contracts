#!/bin/bash

# ProjectLighthouseV4 Deployment Script for Base Mainnet
# Usage: ./deploy.sh

set -e  # Exit on any error

echo "🚀 ProjectLighthouseV4 Base Mainnet Deployment"
echo "================================================"

# Check if PRIVATE_KEY is set
if [ -z "$PRIVATE_KEY" ]; then
    echo "❌ Error: PRIVATE_KEY environment variable is not set"
    echo "Please set your private key:"
    echo "export PRIVATE_KEY=your_private_key_here"
    exit 1
fi

# Check if RPC_URL is set (optional, will use default if not)
if [ -z "$RPC_URL" ]; then
    echo "ℹ️  Using default Base mainnet RPC URL"
    export RPC_URL="https://mainnet.base.org"
else
    echo "ℹ️  Using custom RPC URL: $RPC_URL"
fi

# Check if we have enough ETH for deployment
echo "🔍 Checking deployer balance..."
DEPLOYER_ADDRESS=$(cast wallet address --private-key $PRIVATE_KEY)
BALANCE=$(cast balance $DEPLOYER_ADDRESS --rpc-url $RPC_URL)
echo "Deployer address: $DEPLOYER_ADDRESS"
echo "Balance: $(cast --to-eth $BALANCE) ETH"

# Check if balance is sufficient (estimate ~0.01 ETH for deployment)
if [ $(cast --to-wei 0.01) -gt $BALANCE ]; then
    echo "❌ Error: Insufficient balance for deployment"
    echo "Need at least 0.01 ETH, have $(cast --to-eth $BALANCE) ETH"
    exit 1
fi

echo "✅ Sufficient balance for deployment"

# Compile the contract
echo "🔨 Compiling ProjectLighthouseV4..."
forge build --force

# Run deployment
echo "🚀 Deploying to Base mainnet..."
forge script script/Deploy.s.sol:DeployScript \
    --fork-url $RPC_URL \
    --broadcast \
    --verify \
    --etherscan-api-key $ETHERSCAN_API_KEY \
    --verifier-url https://api.basescan.org/api

echo ""
echo "🎉 Deployment completed successfully!"
echo "================================================"
echo "Contract deployed to Base mainnet"
echo "Check the output above for the contract address"
echo ""
echo "Next steps:"
echo "1. Save the contract address from the output above"
echo "2. Verify the contract on BaseScan if verification failed"
echo "3. Update your frontend configuration"
echo "4. Test the contract functions"
echo ""
echo "Useful commands:"
echo "- View contract on BaseScan: https://basescan.org/address/CONTRACT_ADDRESS"
echo "- Check contract balance: cast balance CONTRACT_ADDRESS --rpc-url $RPC_URL"
echo "- Get contract owner: cast call CONTRACT_ADDRESS 'owner()' --rpc-url $RPC_URL"
