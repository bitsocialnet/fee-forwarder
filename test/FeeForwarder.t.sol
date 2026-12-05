// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {Test} from "forge-std/Test.sol";
import {SafeTransferLib} from "@solady/src/utils/SafeTransferLib.sol";
import {FeeForwarder} from "../src/FeeForwarder.sol";
import {
    StrictRecipient,
    RevertingRecipient,
    GasBurningRecipient,
    ReentrantRecipient,
    StipendSender,
    SelfDestructor,
    MockERC20,
    NoReturnERC20,
    FalseERC20,
    MockERC721
} from "./Mocks.sol";

contract FeeForwarderTest is Test {
    /// @dev The BSIP-24 parent binding suffix of its test vector.
    bytes constant SUFFIX =
        hex"a1616da16762736f2d74697058209e70d347eb27e5edfa2b03409b020ecdaba0997a7a4806a5c441694ea6bf9b5d002e0280218021802180218021802180218021";

    StrictRecipient recipient;
    FeeForwarder forwarder;
    address tipper = makeAddr("tipper");
    address stranger = makeAddr("stranger");

    function setUp() public {
        recipient = new StrictRecipient();
        forwarder = new FeeForwarder(address(recipient));
        vm.deal(tipper, type(uint128).max);
    }

    function _send(bytes memory data, uint256 value) internal {
        vm.prank(tipper);
        (bool ok,) = address(forwarder).call{value: value}(data);
        assertTrue(ok, "send rejected");
    }

    // ---------------------------------------------------------------- constructor

    function test_constructor_setsRecipient() public view {
        assertEq(forwarder.RECIPIENT(), address(recipient));
    }

    function test_constructor_revertsForRecipientWithoutCode() public {
        vm.expectRevert(FeeForwarder.NoCode.selector);
        new FeeForwarder(makeAddr("eoa"));
    }

    function test_constructor_revertsForZeroAddress() public {
        vm.expectRevert(FeeForwarder.NoCode.selector);
        new FeeForwarder(address(0));
    }

    function test_noStorage() public view {
        assertEq(vm.load(address(forwarder), bytes32(0)), bytes32(0));
    }

    // ---------------------------------------------------------------- accepting sends

    function test_acceptsPlainSend() public {
        _send("", 1 ether);
        assertEq(address(forwarder).balance, 1 ether);
    }

    function test_acceptsBsip24Suffix() public {
        assertEq(SUFFIX.length, 65);
        _send(SUFFIX, 1 ether);
        assertEq(address(forwarder).balance, 1 ether);
    }

    function test_acceptsSelectorLikeData() public {
        _send(abi.encodeWithSignature("transfer(address,uint256)", stranger, 1), 1 wei);
        _send(hex"01", 1 wei);
        assertEq(address(forwarder).balance, 2 wei);
    }

    function test_acceptsSendWithoutValue() public {
        _send(SUFFIX, 0);
        assertEq(address(forwarder).balance, 0);
    }

    function test_plainSendWorksWithStipend() public {
        StipendSender s = new StipendSender();
        s.send{value: 1 ether}(payable(address(forwarder)));
        assertEq(address(forwarder).balance, 1 ether);
    }

    function testFuzz_acceptsAnySend(bytes calldata data, uint96 value) public {
        // The two selectors of the forwarder's own functions are not plain sends.
        if (data.length >= 4) {
            bytes4 sel = bytes4(data[:4]);
            vm.assume(
                sel != forwarder.sweep.selector && sel != forwarder.sweepToken.selector
                    && sel != forwarder.RECIPIENT.selector
            );
        }
        _send(data, value);
        assertEq(address(forwarder).balance, value);
    }

    // ---------------------------------------------------------------- sweep

    function test_sweep_sendsWholeBalance() public {
        _send(SUFFIX, 3 ether);
        vm.prank(stranger);
        forwarder.sweep();
        assertEq(address(forwarder).balance, 0);
        assertEq(address(recipient).balance, 3 ether);
        assertEq(recipient.received(), 3 ether);
        assertEq(recipient.calls(), 1);
    }

    function test_sweep_sendsWithoutData() public {
        _send(SUFFIX, 1 ether);
        vm.expectCall(address(recipient), 1 ether, "");
        forwarder.sweep();
    }

    function test_sweep_passesMoreThanStipend() public {
        // StrictRecipient writes two storage slots and emits an event: far over 2300 gas.
        StipendSender s = new StipendSender();
        vm.expectRevert();
        s.send{value: 1}(payable(address(recipient)));

        _send("", 1 ether);
        forwarder.sweep();
        assertEq(recipient.received(), 1 ether);
    }

    function test_sweep_zeroBalanceDoesNothing() public {
        RevertingRecipient r = new RevertingRecipient();
        FeeForwarder f = new FeeForwarder(address(r));
        // Would revert if it called the recipient.
        f.sweep();
    }

    function test_sweep_secondSweepDoesNothing() public {
        _send("", 1 ether);
        forwarder.sweep();
        forwarder.sweep();
        assertEq(recipient.calls(), 1);
        assertEq(address(recipient).balance, 1 ether);
    }

    function test_sweep_revertsWhenRecipientReverts() public {
        RevertingRecipient r = new RevertingRecipient();
        FeeForwarder f = new FeeForwarder(address(r));
        vm.deal(address(f), 1 ether);
        vm.expectRevert(FeeForwarder.SweepFailed.selector);
        f.sweep();
        assertEq(address(f).balance, 1 ether);
    }

    function test_sweep_revertsCleanlyWhenRecipientBurnsAllGas() public {
        GasBurningRecipient r = new GasBurningRecipient();
        FeeForwarder f = new FeeForwarder(address(r));
        vm.deal(address(f), 1 ether);
        // The 1/64 of the gas the call keeps back is enough to revert with SweepFailed.
        vm.expectRevert(FeeForwarder.SweepFailed.selector);
        f.sweep{gas: 1_000_000}();
        assertEq(address(f).balance, 1 ether);
        assertEq(address(r).balance, 0);
    }

    function test_sweep_reentrancyForwardsEverythingOnce() public {
        ReentrantRecipient r = new ReentrantRecipient();
        FeeForwarder f = new FeeForwarder(address(r));
        r.setForwarder(f);
        vm.deal(address(f), 10 ether);
        f.sweep();
        assertEq(address(f).balance, 0);
        assertEq(address(r).balance, 10 ether);
        // 10 ether, then the 5 it sent back and swept again.
        assertEq(r.received(), 15 ether);
        assertEq(r.depth(), 2);
    }

    function test_sweep_forwardsCoinThatArrivedWithoutACall() public {
        new SelfDestructor{value: 2 ether}(payable(address(forwarder)));
        assertEq(address(forwarder).balance, 2 ether);
        forwarder.sweep();
        assertEq(address(recipient).balance, 2 ether);
    }

    function test_sweep_forwardsDealtBalance() public {
        vm.deal(address(forwarder), 7 ether);
        forwarder.sweep();
        assertEq(address(recipient).balance, 7 ether);
    }

    function testFuzz_sweep_manySendsThenOneSweep(uint64[8] calldata amounts, address caller)
        public
    {
        uint256 total;
        for (uint256 i; i < amounts.length; ++i) {
            _send(i % 2 == 0 ? SUFFIX : bytes(""), amounts[i]);
            total += amounts[i];
        }
        vm.prank(caller);
        forwarder.sweep();
        assertEq(address(forwarder).balance, 0);
        assertEq(address(recipient).balance, total);
        assertEq(recipient.calls(), total == 0 ? 0 : 1);
    }

    // ---------------------------------------------------------------- sweepToken

    function test_sweepToken_standardToken() public {
        MockERC20 t = new MockERC20();
        t.mint(address(forwarder), 100);
        vm.prank(stranger);
        forwarder.sweepToken(address(t));
        assertEq(t.balanceOf(address(forwarder)), 0);
        assertEq(t.balanceOf(address(recipient)), 100);
    }

    function test_sweepToken_tokenWithoutReturnValue() public {
        NoReturnERC20 t = new NoReturnERC20();
        t.mint(address(forwarder), 100);
        forwarder.sweepToken(address(t));
        assertEq(t.balanceOf(address(recipient)), 100);
    }

    function test_sweepToken_revertsWhenTransferReturnsFalse() public {
        FalseERC20 t = new FalseERC20();
        t.mint(address(forwarder), 100);
        vm.expectRevert(SafeTransferLib.TransferFailed.selector);
        forwarder.sweepToken(address(t));
    }

    function test_sweepToken_zeroBalanceDoesNothing() public {
        MockERC20 t = new MockERC20();
        t.setRevertOnZero(true);
        forwarder.sweepToken(address(t));
        assertEq(t.balanceOf(address(recipient)), 0);
    }

    function test_sweepToken_addressWithoutCodeDoesNothing() public {
        forwarder.sweepToken(makeAddr("not a token"));
        forwarder.sweepToken(address(0));
    }

    function test_sweepToken_leavesNativeBalance() public {
        MockERC20 t = new MockERC20();
        t.mint(address(forwarder), 1);
        _send("", 1 ether);
        forwarder.sweepToken(address(t));
        assertEq(address(forwarder).balance, 1 ether);
    }

    function testFuzz_sweepToken(uint256 amount, address caller) public {
        MockERC20 t = new MockERC20();
        t.mint(address(forwarder), amount);
        vm.prank(caller);
        forwarder.sweepToken(address(t));
        assertEq(t.balanceOf(address(forwarder)), 0);
        assertEq(t.balanceOf(address(recipient)), amount);
    }

    // ---------------------------------------------------------------- NFTs

    function test_rejectsSafeTransferOfNft() public {
        MockERC721 nft = new MockERC721();
        nft.mint(tipper, 1);
        vm.prank(tipper);
        vm.expectRevert();
        nft.safeTransferFrom(tipper, address(forwarder), 1);
        assertEq(nft.ownerOf(1), tipper);
    }
}
