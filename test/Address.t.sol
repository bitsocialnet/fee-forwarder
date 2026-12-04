// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {Test} from "forge-std/Test.sol";
import {Deployment} from "../script/Deployment.sol";

/// @notice Fails when anything changes the init code, and so the address on every chain.
contract AddressTest is Test {
    function test_initCodeHashIsPinned() public pure {
        assertEq(keccak256(Deployment.initCode()), Deployment.INIT_CODE_HASH);
    }

    function test_addressIsPinned() public pure {
        assertEq(Deployment.predict(), Deployment.FORWARDER);
    }

    function test_addressMatchesForgeComputation() public pure {
        assertEq(
            vm.computeCreate2Address(
                Deployment.SALT, Deployment.INIT_CODE_HASH, Deployment.CREATE2_DEPLOYER
            ),
            Deployment.FORWARDER
        );
    }
}
