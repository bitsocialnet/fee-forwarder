// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {Test, console2} from "forge-std/Test.sol";
import {FeeForwarder} from "../src/FeeForwarder.sol";
import {Deployment} from "../script/Deployment.sol";
import {Deploy} from "../script/Deploy.s.sol";
import {StipendSender} from "./Mocks.sol";

interface IERC20 {
    function balanceOf(address) external view returns (uint256);
}

/// @notice Against the real fee Safe on an Ethereum mainnet fork. The RPC comes from
///         MAINNET_RPC_URL, else the `main` endpoint in foundry.toml.
///
///         The fork is at the latest block, not a pinned one: the public endpoint serves no
///         archive state, so a pinned block would need a paid RPC. Once the forwarder is on
///         mainnet, `setUp` empties its address instead, and every test still deploys it.
contract ForkTest is Test {
    bytes constant SUFFIX =
        hex"a1616da16762736f2d74697058209e70d347eb27e5edfa2b03409b020ecdaba0997a7a4806a5c441694ea6bf9b5d002e0280218021802180218021802180218021";

    address constant SAFE = Deployment.SAFE;
    address constant USDC = 0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48;
    address constant USDT = 0xdAC17F958D2ee523a2206206994597C13D831ec7;

    address tipper = makeAddr("tipper");
    address stranger = makeAddr("stranger");

    /// @dev The code at the forwarder address on mainnet; empty until it is deployed.
    bytes mainnetCode;

    function setUp() public {
        // CI passes an unset secret as an empty string, so treat empty as unset.
        string memory rpc = vm.envOr("MAINNET_RPC_URL", string(""));
        vm.createSelectFork(bytes(rpc).length == 0 ? "main" : rpc);
        vm.deal(tipper, 100 ether);

        // CREATE2 needs an address with no code and nonce 0. The forwarder has no storage, so
        // clearing the code, the nonce and the balance puts the address back as it was.
        mainnetCode = Deployment.FORWARDER.code;
        if (mainnetCode.length != 0) {
            vm.etch(Deployment.FORWARDER, "");
            vm.resetNonce(Deployment.FORWARDER);
            vm.deal(Deployment.FORWARDER, 0);
        }
    }

    function _deploy() internal returns (FeeForwarder f) {
        (bool ok, bytes memory ret) = Deployment.CREATE2_DEPLOYER
            .call(abi.encodePacked(Deployment.SALT, Deployment.initCode()));
        assertTrue(ok, "CREATE2 deployer failed");
        // The deployer returns the 20 bytes of the new address.
        assertEq(ret.length, 20);
        // forge-lint: disable-next-line(unsafe-typecast)
        assertEq(address(bytes20(ret)), Deployment.FORWARDER);
        f = FeeForwarder(payable(Deployment.FORWARDER));
    }

    // ---------------------------------------------------------------- the Safe itself

    function test_fork_safeHasCode() public view {
        assertGt(SAFE.code.length, 0);
    }

    function test_fork_safeRejectsSendWithSuffix() public {
        vm.prank(tipper);
        (bool ok,) = SAFE.call{value: 1}(SUFFIX);
        assertFalse(ok, "the Safe now accepts data; the forwarder may not be needed");
    }

    function test_fork_safeAcceptsPlainSend() public {
        uint256 before = SAFE.balance;
        vm.prank(tipper);
        (bool ok,) = SAFE.call{value: 1}("");
        assertTrue(ok);
        assertEq(SAFE.balance, before + 1);
    }

    function test_fork_safeReceiveCostsMoreThanStipend() public {
        StipendSender s = new StipendSender();
        vm.prank(tipper);
        vm.expectRevert();
        s.send{value: 1}(payable(SAFE));

        uint256 g = gasleft();
        (bool ok,) = SAFE.call{value: 1}("");
        uint256 used = g - gasleft();
        assertTrue(ok);
        console2.log("gas for a plain send to the Safe", used);
        assertGt(used, 2300);
    }

    // ---------------------------------------------------------------- deployment

    function test_fork_mainnetCodeIsEmptyOrThisBuild() public {
        if (mainnetCode.length == 0) return;
        assertEq(mainnetCode, address(_deploy()).code, "mainnet code differs from this build");
    }

    function test_fork_deployThroughCreate2Deployer() public {
        FeeForwarder f = _deploy();
        assertEq(f.RECIPIENT(), SAFE);
        assertGt(address(f).code.length, 0);
    }

    function test_fork_deployScript() public {
        FeeForwarder f = new Deploy().run();
        assertEq(address(f), Deployment.FORWARDER);
        assertEq(f.RECIPIENT(), SAFE);
        // A second run finds it and does nothing.
        assertEq(address(new Deploy().run()), Deployment.FORWARDER);
    }

    function test_fork_deployRevertsWhereTheSafeHasNoCode() public {
        vm.etch(SAFE, "");
        (bool ok,) = Deployment.CREATE2_DEPLOYER
            .call(abi.encodePacked(Deployment.SALT, Deployment.initCode()));
        assertFalse(ok);
        assertEq(Deployment.FORWARDER.code.length, 0);
    }

    // ---------------------------------------------------------------- end to end

    function test_fork_nativeFeeThroughForwarder() public {
        FeeForwarder f = _deploy();
        uint256 before = SAFE.balance;

        vm.prank(tipper);
        (bool ok,) = address(f).call{value: 0.01 ether}(SUFFIX);
        assertTrue(ok);
        vm.prank(tipper);
        (ok,) = address(f).call{value: 0.02 ether}(SUFFIX);
        assertTrue(ok);

        vm.prank(stranger);
        uint256 g = gasleft();
        f.sweep{gas: 100_000}();
        console2.log("gas for sweep to the Safe", g - gasleft());

        assertEq(address(f).balance, 0);
        assertEq(SAFE.balance, before + 0.03 ether);
    }

    function test_fork_sweepUsdc() public {
        FeeForwarder f = _deploy();
        uint256 before = IERC20(USDC).balanceOf(SAFE);
        deal(USDC, address(f), 123e6);
        vm.prank(stranger);
        f.sweepToken(USDC);
        assertEq(IERC20(USDC).balanceOf(address(f)), 0);
        assertEq(IERC20(USDC).balanceOf(SAFE), before + 123e6);
    }

    function test_fork_sweepUsdtWithoutReturnValue() public {
        FeeForwarder f = _deploy();
        uint256 before = IERC20(USDT).balanceOf(SAFE);
        deal(USDT, address(f), 456e6);
        vm.prank(stranger);
        f.sweepToken(USDT);
        assertEq(IERC20(USDT).balanceOf(address(f)), 0);
        assertEq(IERC20(USDT).balanceOf(SAFE), before + 456e6);
    }

    /// forge-config: default.fuzz.runs = 25
    function testFuzz_fork_nativeFee(uint96 amount) public {
        FeeForwarder f = _deploy();
        uint256 before = SAFE.balance;
        vm.deal(tipper, amount);
        vm.prank(tipper);
        (bool ok,) = address(f).call{value: amount}(SUFFIX);
        assertTrue(ok);
        f.sweep();
        assertEq(SAFE.balance, before + amount);
    }
}
