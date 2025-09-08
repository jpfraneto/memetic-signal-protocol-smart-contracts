# ProjectLighthouseV17 Deployment Guide

## 🚀 Quick Deploy

### 1. Setup Environment
```bash
# Copy environment template
cp .env.example .env

# Edit .env with your values
nano .env
```

### 2. Required Environment Variables
```bash
PRIVATE_KEY=your_deployer_private_key
BACKEND_SIGNER_ADDRESS=0x... # Address that signs FID authorizations
MFS_PROCESSOR_ADDRESS=0x...  # Address that processes signals and updates MFS
RPC_URL=https://your-rpc-url
ETHERSCAN_API_KEY=your_api_key # Optional, for verification
```

### 3. Deploy Commands

**Base (Recommended):**
```bash
forge script script/DeployV17.s.sol --rpc-url $RPC_URL --private-key $PRIVATE_KEY --broadcast --verify
```

**Mainnet:**
```bash
forge script script/DeployV17.s.sol --rpc-url $MAINNET_RPC_URL --private-key $PRIVATE_KEY --broadcast --verify
```

## 📋 Post-Deployment Checklist

1. ✅ Contract deployed and verified
2. ✅ Save contract address from deployment-info.md  
3. ✅ Configure backend with new contract address
4. ✅ Test signal creation with authorized wallet
5. ✅ Test MFS processing after signal expiration
6. ✅ Set up automated MFS processing
7. ✅ Monitor gas usage and optimize if needed

## 🔧 Contract Configuration

The contract deploys with these settings:
- **Daily Signal Limit:** 1 per FID
- **Max Duration:** 333 days  
- **MFS Precision:** 18 decimals
- **Decay Lambda:** 0.888

## 🎯 Ready for Monday, September 8th, 2pm Chile Time! 

Your Memetic Layer Protocol is production-ready.