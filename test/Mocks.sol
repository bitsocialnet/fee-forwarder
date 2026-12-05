// SPDX-License-Identifier: MIT
pragma solidity 0.8.33;

import {FeeForwarder} from "../src/FeeForwarder.sol";

/// @dev Accepts only a plain send without data, like a Safe, and spends well over the 2300-gas
///      stipend doing it.
contract StrictRecipient {
    uint256 public received;
    uint256 public calls;

    event Received(address from, uint256 amount);

    receive() external payable {
        received += msg.value;
        calls += 1;
        emit Received(msg.sender, msg.value);
    }
}

contract RevertingRecipient {
    receive() external payable {
        revert("no");
    }
}

/// @dev Burns all the gas it is given.
contract GasBurningRecipient {
    receive() external payable {
        while (true) {}
    }
}

/// @dev On the first payment, sends half of it back to the forwarder and calls `sweep` again
///      from inside its own `receive`.
contract ReentrantRecipient {
    FeeForwarder public forwarder;
    uint256 public received;
    uint256 public depth;

    function setForwarder(FeeForwarder f) external {
        forwarder = f;
    }

    receive() external payable {
        received += msg.value;
        depth += 1;
        if (depth == 1) {
            (bool ok,) = address(forwarder).call{value: msg.value / 2}("");
            require(ok);
            forwarder.sweep();
        }
    }
}

/// @dev Sends its whole balance with `transfer`, the 2300-gas stipend, to show why the
///      forwarder does not.
contract StipendSender {
    function send(address payable to) external payable {
        to.transfer(msg.value);
    }
}

contract SelfDestructor {
    constructor(address payable to) payable {
        selfdestruct(to);
    }
}

/// @dev A standard ERC-20 that returns true and reverts on a transfer of 0.
contract MockERC20 {
    mapping(address => uint256) public balanceOf;
    bool public revertOnZero;

    function setRevertOnZero(bool v) external {
        revertOnZero = v;
    }

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(!revertOnZero || amount != 0, "zero");
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

/// @dev Like USDT: `transfer` returns nothing.
contract NoReturnERC20 {
    mapping(address => uint256) public balanceOf;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function transfer(address to, uint256 amount) external {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
    }
}

/// @dev `transfer` returns false instead of reverting.
contract FalseERC20 {
    mapping(address => uint256) public balanceOf;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function transfer(address, uint256) external pure returns (bool) {
        return false;
    }
}

interface IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4);
}

/// @dev Just enough of ERC-721 for `safeTransferFrom` to a contract.
contract MockERC721 {
    mapping(uint256 => address) public ownerOf;

    function mint(address to, uint256 id) external {
        ownerOf[id] = to;
    }

    function safeTransferFrom(address from, address to, uint256 id) external {
        require(ownerOf[id] == from && msg.sender == from, "not owner");
        ownerOf[id] = to;
        if (to.code.length != 0) {
            require(
                IERC721Receiver(to).onERC721Received(msg.sender, from, id, "")
                    == IERC721Receiver.onERC721Received.selector,
                "unsafe recipient"
            );
        }
    }
}
