// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MiniERC20} from "./MiniERC20.sol";

/// @title Vault
/// @notice Share-based vault over a single ERC-20 asset (ERC-4626 style math,
///         simplified). Deposit assets, receive shares; burn shares, receive
///         a proportional slice of whatever the vault holds.
/// @dev Exchange rate = totalAssets / totalShares. Yield (or loss) shows up as
///      a change in assets held without a change in shares, e.g. when someone
///      transfers assets directly to the vault. Rounding always favours the
///      vault (floor division). Not audited; not for production use.
///
///      Known simplification: no virtual-share offset, so the classic
///      first-depositor / donation inflation attack is NOT mitigated here.
///      That trade-off is documented in the README rather than hidden.
contract Vault {
    MiniERC20 public immutable asset;

    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;

    event Deposit(address indexed user, uint256 assets, uint256 shares);
    event Withdraw(address indexed user, uint256 shares, uint256 assets);

    error ZeroAmount();
    error ZeroShares();
    error InsufficientShares(uint256 have, uint256 want);
    error TransferFailed();

    constructor(MiniERC20 asset_) {
        asset = asset_;
    }

    function totalAssets() public view returns (uint256) {
        return asset.balanceOf(address(this));
    }

    /// @notice Shares minted for `assets` at the current rate (floor).
    function previewDeposit(uint256 assets) public view returns (uint256) {
        uint256 supply = totalShares;
        if (supply == 0) return assets; // bootstrap 1:1
        return (assets * supply) / totalAssets();
    }

    /// @notice Assets returned for `shares` at the current rate (floor).
    function previewWithdraw(uint256 shares) public view returns (uint256) {
        uint256 supply = totalShares;
        if (supply == 0) return 0;
        return (shares * totalAssets()) / supply;
    }

    function deposit(uint256 assets) external returns (uint256 shares) {
        if (assets == 0) revert ZeroAmount();
        shares = previewDeposit(assets);
        if (shares == 0) revert ZeroShares();
        // Effects before interaction; a failed pull reverts everything anyway.
        totalShares += shares;
        sharesOf[msg.sender] += shares;
        if (!asset.transferFrom(msg.sender, address(this), assets)) revert TransferFailed();
        emit Deposit(msg.sender, assets, shares);
    }

    function withdraw(uint256 shares) external returns (uint256 assets) {
        if (shares == 0) revert ZeroAmount();
        uint256 bal = sharesOf[msg.sender];
        if (bal < shares) revert InsufficientShares(bal, shares);
        assets = previewWithdraw(shares);
        sharesOf[msg.sender] = bal - shares;
        totalShares -= shares;
        if (!asset.transfer(msg.sender, assets)) revert TransferFailed();
        emit Withdraw(msg.sender, shares, assets);
    }
}
