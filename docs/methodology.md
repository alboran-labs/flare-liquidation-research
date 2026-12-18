# Notes & Methodology

Details on the 30-day Kinetic Market log census (blocks 74,754,801 to 77,075,000, ending December 17, 2026), the fork replays, and the capacity curve probe.

## 1. 30-Day Liquidation Census

- **Contracts scanned:** All `LiquidateBorrow` logs across Kinetic's three Comptrollers sharing `AllowList` (`0x5fa1B6Cdc8E46BfFEed066E1ECd92F90C663e8CC`):
  - `Iso_FXRP` Comptroller `0x15F69897E6aEBE0463401345543C26d1Fd994abB` (174 events, $748,543.17 debt repaid)
  - `Core` Comptroller `0x8041680Fb73E1Fe5F851e76233DCDfA0f2D2D7c8` (355 events, $536,984.19 debt repaid)
  - `Iso_USDC` Comptroller `0xdcce91d46ecb209645a26b5885500127819beadd` (8 events, $1,405.68 debt repaid)
- **Totals:** 537 liquidations totaling $1,286,933.03 debt repaid (483 events / $959,947.77 during the Dec 3-5 volatility window, blocks 75,960,000 to 76,150,000).
- **AllowList activity:** Of 11 allowlisted addresses on `0x5fa1B6Cdc8E46BfFEed066E1ECd92F90C663e8CC`, one contract executed 93.2% of 30-day dollar volume (311 fills, $1,199,961.64) and 7 addresses recorded zero fills. Zero fills only reflects observed on-chain activity, not ownership or standby readiness.

## 2. Shortfall Windows & Bad Debt Check

- **Onset search:** For each of the ten largest fills (`data/historical-cases.csv`), I queried `Comptroller.getAccountLiquidity(borrower)` at `liquidationBlock - 1` and binary-searched backwards to find the onset block (verifying `shortfall == 0` at `onsetBlock - 1`):
  - **Core #8 (block 76,099,813, `kUSDT0 -> kFLR`):** Underwater at every sampled block (`n=25` evenly spaced blocks from 76,094,506 to 76,099,812; 5,307 blocks / 106.78 minutes), with `shortfall == 0` at block 76,094,505 and max sampled shortfall $5,869.96. `test_CoreFLR_Case8_EarlyOnsetLiquidation_106MinBeforeFill` replays block 76,094,506 directly and clears $34,659.14 (50% close factor) with a 3.4% margin after repay.
  - **Iso_FXRP #6 (block 75,021,904, Nov 21, `isoUSDT0 -> isoFXRP`):** Underwater at every sampled block (`n=25` evenly spaced blocks from 75,020,723 to 75,021,903; 1,181 blocks / 20.67 minutes), with `shortfall == 0` at block 75,020,722 and max sampled shortfall $2,140.69. `test_IsoFXRP_Case6_EarlyOnsetLiquidation_20MinBeforeFill` replays block 75,020,723 directly and clears $53,602.44 with a 4.0% margin after repay.
- **Caveats:** Smaller liquidations still landed during the Dec 4-5 episode, so these intervals are account-specific missed windows rather than a full system outage.
- **Residual bad debt:** All unique liquidated borrowers from the 30-day sample were checked via `getAccountLiquidity` at block 77,075,000: 0 accounts had shortfall above $0.10 ($0.00 total residual bad debt).

## 3. Fork Test Setup (`test/KineticForkProof.t.sol` & `test/KineticCapacity.t.sol`)

1. **Block pinning:** Historical fill tests (#2, #4, #10) pin to `liquidationBlock - 1` with `vm.warp(realBlockTimestamp)`; onset tests (#8, #6) pin to the exact onset block (76,094,506 and 75,020,723); the capacity curves pin to the census end block (77,075,000).
2. **Mock scope:** Only `AllowList.allowed(address(liquidator)) == true` is mocked via `vm.mockCall` during execution tests. `test_AllowListEnforcement_RevertsUnauthorized` runs with zero mocks and confirms Kinetic's Comptroller returns `Error.UNAUTHORIZED` (1).
3. **Accounting checks:**
   - Execution tests start with zero token balance on the reference contract, flash-borrow `repayAmount` from Morpho Blue (`0xF4346F5132e810f80a28487a79c7559d9797E8B0`, 0% fee), sell 100% of seized collateral (asserting `FXRP.balanceOf == 0` and `WFLR.balanceOf == 0` afterward), and verify surplus and cToken cash inflows via `IERC20(USDT0).balanceOf` deltas.
   - Spot moves come directly from pre- and post-tx Uniswap V3 `slot0().sqrtPriceX96`.
4. **Capacity curve probe (`test/KineticCapacity.t.sol`):**
   - Reads `closeFactorMantissa`, `liquidationIncentiveMantissa`, `markets(cToken)`, `protocolSeizeShareMantissa`, and `oracle.getUnderlyingPrice` on-chain at block 77,075,000 without hardcoding parameters.
   - Funds a local swap probe with FXRP via `vm.prank(ISO_FXRP)` (using existing cToken cash) and with native FLR via `vm.deal`, then sells the exact net seized collateral for debt sizes from $10k to $250k.
   - Bounds each V3 swap price excursion to ~19% (nearly 3x Kinetic's 6.7% net liquidator bonus) so exhausted pools stop scanning empty ticks while leaving all clearing points and break-even transitions unaffected.
5. **Scope limits:**
   - Gas numbers from `forge test` measure call-frame `gasleft()` deltas (excluding 21k intrinsic tx gas and calldata).
   - Both `ReferenceLiquidator.sol` and `SwapProbe` use static splits across V3 and V2 pools only (no SparkDEX V4 hook routing) to keep the public repo self-contained. Incumbent Dec 4 fills (#2, #10) already used multi-venue SparkDEX and Enosys routing.
