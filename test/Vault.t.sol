// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {MiniERC20} from "../src/MiniERC20.sol";
import {Vault} from "../src/Vault.sol";

/// @notice Minimal Foundry cheatcode interface (subset actually used),
///         so this repo needs no forge-std dependency.
interface Vm {
    function prank(address msgSender) external;
    function expectRevert(bytes4 revertData) external;
    function expectRevert(bytes calldata revertData) external;
}

/// @notice Tiny assertion helpers instead of forge-std's Test.
abstract contract MiniTest {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    function assertEq(uint256 a, uint256 b, string memory what) internal pure {
        require(a == b, what);
    }

    function assertTrue(bool cond, string memory what) internal pure {
        require(cond, what);
    }

    function bound(uint256 x, uint256 lo, uint256 hi) internal pure returns (uint256) {
        return lo + (x % (hi - lo + 1));
    }
}

contract VaultTest is MiniTest {
    MiniERC20 internal token;
    Vault internal vault;

    address internal alice = address(0xA11CE);
    address internal bob = address(0xB0B);

    function setUp() public {
        token = new MiniERC20("Test Asset", "TAST");
        vault = new Vault(token);
        token.mint(alice, 1_000_000 ether);
        token.mint(bob, 1_000_000 ether);
    }

    function _depositAs(address user, uint256 assets) internal returns (uint256 shares) {
        vm.prank(user);
        token.approve(address(vault), assets);
        vm.prank(user);
        shares = vault.deposit(assets);
    }

    // --- ERC20 basics -------------------------------------------------------

    function test_Erc20TransferAndAllowance() public {
        vm.prank(alice);
        token.transfer(bob, 100 ether);
        assertEq(token.balanceOf(bob), 1_000_100 ether, "bob balance");

        vm.prank(alice);
        token.approve(bob, 50 ether);
        vm.prank(bob);
        token.transferFrom(alice, bob, 50 ether);
        assertEq(token.allowance(alice, bob), 0, "allowance spent");
    }

    function test_Erc20TransferInsufficientBalanceReverts() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(MiniERC20.InsufficientBalance.selector, 1_000_000 ether, 2_000_000 ether));
        token.transfer(bob, 2_000_000 ether);
    }

    // --- Vault behaviour ----------------------------------------------------

    function test_FirstDepositIsOneToOne() public {
        uint256 shares = _depositAs(alice, 100 ether);
        assertEq(shares, 100 ether, "bootstrap shares");
        assertEq(vault.totalAssets(), 100 ether, "vault assets");
        assertEq(vault.totalShares(), 100 ether, "vault shares");
    }

    function test_SecondDepositAtSameRate() public {
        _depositAs(alice, 100 ether);
        uint256 shares = _depositAs(bob, 50 ether);
        assertEq(shares, 50 ether, "bob shares at 1:1");
    }

    function test_YieldAccruesToShareholders() public {
        _depositAs(alice, 100 ether);
        _depositAs(bob, 100 ether);
        // Simulate yield: 100 extra assets arrive without new shares.
        token.mint(address(vault), 100 ether);
        // Rate is now 300 assets / 200 shares = 1.5
        assertEq(vault.previewWithdraw(100 ether), 150 ether, "alice preview");
        vm.prank(alice);
        uint256 got = vault.withdraw(100 ether);
        assertEq(got, 150 ether, "alice withdraws principal + yield");
        vm.prank(bob);
        assertEq(vault.withdraw(100 ether), 150 ether, "bob same");
        assertEq(vault.totalAssets(), 0, "vault drained exactly");
    }

    function test_DepositAfterYieldBuysFewerShares() public {
        _depositAs(alice, 100 ether);
        token.mint(address(vault), 100 ether); // rate 2 assets per share
        uint256 shares = _depositAs(bob, 100 ether);
        assertEq(shares, 50 ether, "bob buys at 2:1");
    }

    function test_WithdrawMoreSharesThanOwnedReverts() public {
        _depositAs(alice, 10 ether);
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSelector(Vault.InsufficientShares.selector, 10 ether, 11 ether));
        vault.withdraw(11 ether);
    }

    function test_ZeroDepositReverts() public {
        vm.prank(alice);
        vm.expectRevert(Vault.ZeroAmount.selector);
        vault.deposit(0);
    }

    function test_PartialWithdrawKeepsRemainder() public {
        _depositAs(alice, 100 ether);
        vm.prank(alice);
        uint256 got = vault.withdraw(40 ether);
        assertEq(got, 40 ether, "partial out");
        assertEq(vault.sharesOf(alice), 60 ether, "shares left");
        assertEq(vault.totalAssets(), 60 ether, "assets left");
    }

    // --- Fuzz ---------------------------------------------------------------

    /// Deposit then immediately withdraw everything: user can never gain,
    /// and at a clean 1:1 bootstrap rate they get exactly their deposit back.
    function testFuzz_DepositWithdrawRoundTrip(uint256 amount) public {
        amount = bound(amount, 1, 1_000_000 ether);
        uint256 shares = _depositAs(alice, amount);
        assertEq(shares, amount, "1:1 bootstrap");
        vm.prank(alice);
        uint256 got = vault.withdraw(shares);
        assertEq(got, amount, "round trip exact");
        assertEq(vault.totalAssets(), 0, "empty after");
        assertEq(vault.totalShares(), 0, "no shares after");
    }

    /// Two depositors + arbitrary yield: total withdrawn never exceeds
    /// total deposited + yield, and the vault is left with at most dust
    /// from floor rounding (here: exactly 0, last withdrawer sweeps rest).
    function testFuzz_TwoDepositorsWithYield(uint256 a, uint256 b, uint256 yield_) public {
        a = bound(a, 1 ether, 100_000 ether);
        b = bound(b, 1 ether, 100_000 ether);
        yield_ = bound(yield_, 0, 100_000 ether);

        uint256 sharesA = _depositAs(alice, a);
        uint256 sharesB = _depositAs(bob, b);
        if (yield_ > 0) token.mint(address(vault), yield_);

        vm.prank(alice);
        uint256 outA = vault.withdraw(sharesA);
        vm.prank(bob);
        uint256 outB = vault.withdraw(sharesB);

        assertTrue(outA + outB <= a + b + yield_, "never pays out more than held");
        assertEq(outA + outB + vault.totalAssets(), a + b + yield_, "conservation");
        assertEq(vault.totalShares(), 0, "all shares burned");
    }

    /// Depositing at a moved rate: shares received, valued at the same rate,
    /// are worth at most the assets put in (rounding favours the vault).
    function testFuzz_DepositNeverMintsFreeValue(uint256 seed, uint256 amount) public {
        uint256 seedDeposit = bound(seed, 1 ether, 10_000 ether);
        amount = bound(amount, 2, 100_000 ether); // >=2 so shares >=1 at 2:1 rate
        _depositAs(alice, seedDeposit);
        token.mint(address(vault), seedDeposit); // push rate to 2:1

        uint256 shares = _depositAs(bob, amount);
        uint256 valueBack = vault.previewWithdraw(shares);
        assertTrue(valueBack <= amount, "no free value from rounding");
    }
}
