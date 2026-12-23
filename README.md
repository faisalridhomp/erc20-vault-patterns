# erc20-vault-patterns

A minimal ERC-20 token and a share-based vault over it, written from scratch
in Solidity with Foundry. No external dependencies — not even forge-std
(the tests declare the few cheatcodes they use themselves).

## What's inside

- `src/MiniERC20.sol` — ERC-20 with `transfer`, `transferFrom`, `approve`,
  allowances (including the `type(uint256).max` infinite-approval shortcut)
  and a permissionless `mint`, because it exists to be a test asset.
- `src/Vault.sol` — deposit assets, receive shares; burn shares, receive a
  proportional slice of the vault's balance. This is the ERC-4626 exchange-rate
  idea in simplified form:
  - `shares = assets * totalShares / totalAssets` (1:1 for the first deposit)
  - `assets = shares * totalAssets / totalShares`
  - Yield is just assets arriving without new shares (the tests simulate it
    by minting straight into the vault), which raises the rate for everyone.
  - Rounding is floor division, so it always favours the vault, never the
    depositor.
- `test/Vault.t.sol` — unit tests plus fuzz tests (256 runs each by default):
  deposit/withdraw round-trip, two depositors with arbitrary yield
  (conservation: never pays out more than it holds), and "depositing at a
  moved rate never mints free value".

## Run it

```bash
forge test        # 12 tests
forge test -vv    # with logs/gas
```

Requires Foundry. Solidity 0.8.26 is pinned in `foundry.toml`; forge will
download that compiler on first run if you don't have it.

## Test results

Verified locally with forge 1.9.0:

```
Ran 1 test suite: 12 tests passed, 0 failed, 0 skipped
```

## Limitations — read before copying

- **Not audited. Learning/portfolio code, not production code.**
- The vault has **no virtual-share offset**, so the classic first-depositor
  ("donation"/inflation) attack against share vaults is *not* mitigated.
  A production vault (e.g. OpenZeppelin's ERC4626) adds virtual shares/assets
  for exactly this reason.
- It is not a full ERC-4626 implementation: no `redeem`/`mint` entry points,
  no deposit limits, no ERC-20 share token (shares are internal balances).
- `MiniERC20.mint` is permissionless by design, and the vault assumes a
  well-behaved asset (no transfer fees, no rebasing, returns `bool`).
