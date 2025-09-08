// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/ProjectLighthouseV19.sol";

contract DeployScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        
        vm.startBroadcast(deployerPrivateKey);
        
        // Backend signer address - used for EIP-712 authorization
        address backendSigner = 0xff332632610fA46c1D35994958b193fb73A6231a;
        
        // MFS processor is the owner (deployer wallet)
        address mfsProcessor = vm.addr(deployerPrivateKey);
        
        // Deploy the contract
        ProjectLighthouseV19 protocol = new ProjectLighthouseV19(backendSigner, mfsProcessor);
        
        console.log("ProjectLighthouseV19 deployed at:", address(protocol));
        console.log("Backend signer:", backendSigner);
        console.log("MFS processor:", mfsProcessor);
        console.log("Owner:", protocol.owner());
        console.log("Deployment timestamp:", protocol.deploymentTimestamp());
        console.log("Daily signal limit:", protocol.DAILY_SIGNAL_LIMIT());

        
        vm.stopBroadcast();
    }
}