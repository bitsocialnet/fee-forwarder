// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {FeeForwarder} from "../src/FeeForwarder.sol";

/// @notice The one deployment of the forwarder: its recipient, its salt and the address that
///         follows from them. The same on every chain where the Safe exists.
library Deployment {
    /// @dev The fee Safe of BSIP-13 (Safe 1.5.0).
    address internal constant SAFE = 0x442A54b2AFEe1db441Df5aA825059d663c96AA6E;

    /// @dev The deterministic deployment proxy, Foundry's default CREATE2 factory.
    address internal constant CREATE2_DEPLOYER = 0x4e59b44847b379578588920cA78FbF26c0B4956C;

    bytes32 internal constant SALT = bytes32(0);

    /// @dev Changes whenever the init code changes. test/Address.t.sol checks both.
    bytes32 internal constant INIT_CODE_HASH =
        0x78822c7dbb79204999c4b729e776d3109897ae7ec3049f4ee3dff2f1d6f1432c;

    address internal constant FORWARDER = 0x44b3E486B9C9BeeA3898F11a67928BaD07E56ebc;

    function initCode() internal pure returns (bytes memory) {
        return abi.encodePacked(type(FeeForwarder).creationCode, abi.encode(SAFE));
    }

    function predict() internal pure returns (address) {
        return address(
            uint160(
                uint256(
                    keccak256(
                        abi.encodePacked(
                            bytes1(0xff), CREATE2_DEPLOYER, SALT, keccak256(initCode())
                        )
                    )
                )
            )
        );
    }
}
