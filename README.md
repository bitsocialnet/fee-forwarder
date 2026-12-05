# fee-forwarder

A contract that accepts any send of native coin, with or without data, and lets anyone forward the
balance to the fee Safe. It is the recipient of the default tipping fees in
[BSIP-24](https://github.com/bitsocialnet/BSIPs/blob/master/BSIPS/bsip-24.md), except `$BSO`
fees, which are burned.

## Why

BSIP-24 puts a 65-byte parent binding in the `data` of every native send, fees included. A Safe
accepts a plain send and reverts on one that carries data, so a native fee cannot be paid to the
Safe directly. The forwarder takes the send, and a sweep passes the coin on without data. See
[BSIPs#74](https://github.com/bitsocialnet/BSIPs/issues/74).

ERC-20 fees go to the forwarder too, so the default config and every client's list of trusted
recipients hold one address for every chain and token.

## The contract

[`src/FeeForwarder.sol`](src/FeeForwarder.sol):

- `RECIPIENT` is immutable, set in the constructor. The constructor reverts when the recipient has
  no code, so the forwarder cannot exist on a chain before the Safe does.
- `receive()` and a payable `fallback()` accept any send and do nothing else.
- `sweep()` sends the whole native balance to `RECIPIENT`, without data and with all remaining gas,
  and reverts if the recipient rejects it. The Safe's `receive` costs about 15,800 gas, more than
  the 2,300 that `transfer` would give it.
- `sweepToken(token)` sends the whole balance of an ERC-20, including tokens whose `transfer`
  returns nothing, such as USDT.
- Both do nothing when the balance is 0, and anyone can call them.
- No owner, no upgrade, no storage, no events. No ERC-721 receiver hook, so an NFT sent with
  `safeTransferFrom` reverts.

Nobody sweeps on a schedule. Anyone can sweep at any time; the maintainers do it by hand when the
balance is worth the gas.

## Deployments

The forwarder is deployed through the deterministic deployment proxy
`0x4e59b44847b379578588920cA78FbF26c0B4956C` with salt `0`, so its address is the same on every
chain where the Safe exists.

| | |
|---|---|
| Recipient (fee Safe, Safe 1.5.0) | `0x442A54b2AFEe1db441Df5aA825059d663c96AA6E` |
| Forwarder | `0x44b3E486B9C9BeeA3898F11a67928BaD07E56ebc` |
| Init code hash | `0x78822c7dbb79204999c4b729e776d3109897ae7ec3049f4ee3dff2f1d6f1432c` |

| Chain | Status |
|---|---|
| Ethereum mainnet (1) | deployed in block 26563728, [transaction](https://etherscan.io/tx/0x5d790d9245d695a4794cc69fac98ff450d9d5e5db00a8430e7cab47750d276fc), verified on [Etherscan](https://etherscan.io/address/0x44b3E486B9C9BeeA3898F11a67928BaD07E56ebc#code) and [Sourcify](https://repo.sourcify.dev/1/0x44b3E486B9C9BeeA3898F11a67928BaD07E56ebc) |

Other chains wait until there is tipping on them and the Safe has been replayed there with its
signers brought in line.

The forwarder existing on a chain does not mean that chain is in use. The deploy is
permissionless, and the constructor only checks that the Safe has code. On another chain anyone
can replay the Safe, which then has its creation-time signers, and deploy the forwarder after it.
So the forwarder's presence says nothing about whether the Safe's signers are in line there. A
chain is in use when the default config and a client's per-chain list of trusted recipients say
so.

## Reproducible bytecode

The address depends on the exact init code. Everything that reaches the bytecode is pinned:
solc 0.8.33, EVM version `paris` (no `PUSH0`, so it runs on any EVM chain), optimizer at 200
runs, no via-IR, no metadata hash and no CBOR metadata, Foundry v1.5.1, and the forge-std and
Solady revisions in the submodules. [`test/Address.t.sol`](test/Address.t.sol) fails when the init
code hash or the address changes.

## Develop

```sh
git clone --recursive https://github.com/bitsocialnet/fee-forwarder
cd fee-forwarder
forge build
forge test                 # unit tests, plus fork tests against the real Safe
forge snapshot --check --no-match-contract Fork --no-match-test Fuzz
```

The fork tests read `MAINNET_RPC_URL`, else the public endpoint in `foundry.toml`. They fork the
latest block. Where the forwarder is already deployed, they empty its address first, deploy it
again and check that the code on mainnet is the code of this build.

## Deploy

Rehearse against a mainnet fork first:

```sh
anvil --fork-url <mainnet-rpc> &
forge script script/Deploy.s.sol:Deploy --rpc-url http://127.0.0.1:8545 \
  --private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80 --broadcast
```

Then on mainnet, from an encrypted Foundry keystore:

```sh
forge script script/Deploy.s.sol:Deploy --rpc-url <mainnet-rpc> --account <keystore> \
  --broadcast --verify
```

The script checks that the Safe and the CREATE2 deployer exist on the chain, that the init code
matches the pinned hash and that the address is the expected one, and does nothing if the
forwarder is already there. Verify on Sourcify as well:

```sh
forge verify-contract 0x44b3E486B9C9BeeA3898F11a67928BaD07E56ebc src/FeeForwarder.sol:FeeForwarder \
  --chain 1 --verifier sourcify \
  --constructor-args $(cast abi-encode "f(address)" 0x442A54b2AFEe1db441Df5aA825059d663c96AA6E)
```

Without the metadata hash, Sourcify gives a partial match. The bytecode still matches.

## License

MIT
