// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {SafeTransferLib} from "@solady/src/utils/SafeTransferLib.sol";

/// @title FeeForwarder
/// @notice Accepts any send of native coin, with or without data, and lets anyone forward the
///         whole balance, or the whole balance of an ERC-20, to a fixed recipient.
/// @dev BSIP-24 puts a 65-byte suffix in the `data` of every native fee. A Safe reverts on a
///      send that carries data, so a native fee to a Safe is paid to this contract instead.
///      No owner, no upgrade, no storage, no events. No ERC-721 receiver hook: no fee is an NFT,
///      so an NFT sent by mistake with `safeTransferFrom` reverts.
contract FeeForwarder {
    /// @notice Where every sweep goes.
    address public immutable RECIPIENT;

    /// @dev The recipient has no code on this chain. Deploying before the Safe exists here
    ///      would let a sweep send the balance to an empty address.
    error NoCode();

    /// @dev The recipient rejected the native coin.
    error SweepFailed();

    constructor(address recipient) {
        if (recipient.code.length == 0) revert NoCode();
        RECIPIENT = recipient;
    }

    receive() external payable {}

    fallback() external payable {}

    /// @notice Send the whole native balance to `RECIPIENT`, without data and with all the
    ///         remaining gas. Does nothing when the balance is 0.
    function sweep() external {
        uint256 amount = address(this).balance;
        if (amount == 0) return;
        (bool ok,) = RECIPIENT.call{value: amount}("");
        if (!ok) revert SweepFailed();
    }

    /// @notice Send the whole balance of `token` to `RECIPIENT`. Does nothing when it is 0.
    /// @dev Handles tokens whose `transfer` returns nothing. Reverts if the transfer fails. The
    ///      balance is read first so that a zero balance sends nothing, since some tokens revert
    ///      on a transfer of 0. An address that is not a token reads as a zero balance.
    function sweepToken(address token) external {
        uint256 amount = SafeTransferLib.balanceOf(token, address(this));
        if (amount == 0) return;
        SafeTransferLib.safeTransfer(token, RECIPIENT, amount);
    }
}
