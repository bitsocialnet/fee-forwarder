// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {Script, console2} from "forge-std/Script.sol";
import {FeeForwarder} from "../src/FeeForwarder.sol";
import {Deployment} from "./Deployment.sol";

/// @notice Deploy the forwarder through the CREATE2 deployer, after checking that the Safe
///         exists on this chain and that the address is the expected one.
///
///   forge script script/Deploy.s.sol:Deploy --rpc-url <rpc> --account <keystore> \
///     --broadcast --verify
contract Deploy is Script {
    function run() external returns (FeeForwarder forwarder) {
        require(Deployment.SAFE.code.length != 0, "the Safe has no code on this chain");
        require(
            Deployment.CREATE2_DEPLOYER.code.length != 0,
            "the CREATE2 deployer has no code on this chain"
        );
        require(
            keccak256(Deployment.initCode()) == Deployment.INIT_CODE_HASH,
            "init code differs from the pinned build"
        );
        require(Deployment.predict() == Deployment.FORWARDER, "unexpected address");

        if (Deployment.FORWARDER.code.length != 0) {
            console2.log("already deployed at", Deployment.FORWARDER);
            return FeeForwarder(payable(Deployment.FORWARDER));
        }

        vm.broadcast();
        forwarder = new FeeForwarder{salt: Deployment.SALT}(Deployment.SAFE);

        require(address(forwarder) == Deployment.FORWARDER, "deployed at an unexpected address");
        require(forwarder.RECIPIENT() == Deployment.SAFE, "unexpected recipient");
        console2.log("FeeForwarder deployed at", address(forwarder));
    }
}
