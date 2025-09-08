// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "forge-std/Script.sol";
import "../src/MemeticSignalProtocol.sol";

contract DeployScript is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        
        vm.startBroadcast(deployerPrivateKey);
        
        
        // Deploy the contract
        MemeticSignalProtocol protocol = new MemeticSignalProtocol();
        
        console.log("MemeticSignalProtocol deployed at:", address(protocol));
        console.log("Backend signer:", msg.sender);
        console.log("MFS processor:", msg.sender);
        console.log("Owner:", protocol.owner());
        console.log("Deployment timestamp:", protocol.deploymentTimestamp());
        console.log("Daily signal limit:", protocol.DAILY_SIGNAL_LIMIT());

        
        vm.stopBroadcast();
    }
}