# Kinetic Market Liquidation Capacity & Time-to-Clear Note

Snapshot block: 77,075,000 (Dec 17, 2026). All parameters below were read directly on-chain from Kinetic's Comptrollers, cTokens, and price oracles via `test/KineticCapacity.t.sol`.

## 1. On-Chain Market Parameters (Block 77,075,000)

| Market | Collateral Factor | Close Factor | Liquidation Incentive | Protocol Seize Share | Net Liquidator Bonus | Break-Even Swap Discount |
|---|---:|---:|---:|---:|---:|---:|
| Iso_FXRP (`isoUSDT0` / `isoFXRP`) | 70.00% | 50.0% | 10.0% (1.10x) | 3.0% | 6.70% | 6.28% |
| Core FLR (`kUSDT0` / `kFLR`) | 70.27% | 50.0% | 10.0% (1.10x) | 3.0% | 6.70% | 6.28% |

Because `protocolSeizeShareMantissa` is 3.0%, Kinetic retains 3.3% of repaid debt value inside `seize()`. A liquidator receives 106.7% of repaid debt in collateral and breaks even on a single-transaction liquidation when execution discount against oracle price reaches `1 - 1 / 1.067 = 6.28%` (before gas).

## 2. Single-Transaction Capacity Curve (V3+V2 Lower Bound)

Using the same V3 and V2 reference pools from `ReferenceLiquidator.sol` (excluding SparkDEX V4 hook pools), selling the seized collateral at block 77,075,000 produces the following clearing profile (`data/capacity-77075000.csv`):

- **Core FLR (`kUSDT0 -> kFLR`):**
  - Single-pool (`0x3c2a` only) clears up to $100k repaid debt (+1.02% margin) and turns sharply negative at $125k (-18.81%).
  - Multi-venue V3+V2 (40% Spark direct, 55% Spark two-hop via FXRP, 5% Blaze V2) clears through $150k (+2.04% margin, 4.36% execution discount, -364 bps on `0x3c2a`, 5.97M swap gas) and crosses break-even between $150k and $250k ($250k sits at -0.96% margin and 7.18% discount).
- **Iso_FXRP (`isoUSDT0 -> isoFXRP`):**
  - On calm Dec 17 liquidity (block 77,075,000), multi-venue V3 (50/10/40) clears through $250k repaid debt (+1.52% margin, 4.84% execution discount, -398 bps on `0x686f`, 9.90M swap gas).
  - Stress-period depth is much thinner: during the Dec 4 selloff (case #2, block 76,046,928), an $80.8k fill reverted on single-pool `0x686f` (-$19.5k shortfall) and cleared multi-venue with 3.2% margin left (-1,195 bps spot move). Calm-day capacity is not a reliable guide to crash-day depth.

## 3. Time-to-Clear Distribution (Top 10 Fills, Nov 17 to Dec 17 2026)

Across the 10 largest liquidations in `data/historical-cases.csv`:

- **Median time to clear:** 13 blocks (about 15 seconds). Eight of the ten fills cleared in 1 to 15 blocks.
- **Two outliers:**
  - Case #6 (`Iso_FXRP`, Nov 21, $53.5k debt): 1,181 blocks (20.7 minutes; underwater at 25/25 sampled blocks between 75,020,723 and 75,021,903).
  - Case #8 (`Core FLR`, Dec 4-5, $34.6k debt): 5,307 blocks (106.8 minutes; underwater at 25/25 sampled blocks between 76,094,506 and 76,099,812).
- Both outliers cleared with zero residual bad debt in the end. One allowlisted contract handled 93.2% of 30-day liquidation volume ($1.20M of $1.29M), while 7 of 11 allowlisted addresses recorded zero fills.

## 4. Caveats

- Single-block snapshot only: pool depth shifts materially during volatility (as shown by comparing block 77,075,000 against Dec 4 case #2).
- Static split weights across V3 and V2 pools only: SparkDEX V4 dynamic-fee pools are excluded, so these curves are lower bounds on available Flare liquidity.
- No modeling of oracle lag, multi-block backrun recovery, or concurrent liquidations hitting the same pools in the same block.
