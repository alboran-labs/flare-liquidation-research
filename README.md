# Kinetic Market Liquidation Research (Flare)

Fork replays of Kinetic liquidations on Flare, Nov 17 to Dec 17 2026. The question is simple: when an account went underwater, could it be cleared in one transaction at that block, and what did that do to the DEX pools?

`src/ReferenceLiquidator.sol` is a small, zero-dependency reference contract using standard Uniswap V3 and V2 pools so anyone can reproduce these runs with `forge test -vv`. It is not for production deployment. Production execution uses a separate verified, non-upgradeable contract scoped to Kinetic markets and my operator key.

## 30-Day Findings (Blocks 74,754,801 to 77,075,000)

- **Concentration:** 537 liquidations ($1,286,933.03 debt repaid) across `Iso_FXRP` ($748.5k), `Core` ($537.0k), and `Iso_USDC` ($1.4k). One allowlisted contract handled 93.2% of dollar volume (311 fills, $1,199,961.64); 7 of 11 allowlisted addresses recorded zero fills over the 30 days.
- **Two delayed clearances that were clearable at onset:**
  - **Core #8** (Dec 4-5, block 76,099,813, $34.6k `kUSDT0 -> kFLR`): underwater at every sampled block (n=25) from block 76,094,506 to 76,099,812 (5,307 blocks / 106.8 minutes), max sampled shortfall $5,869.96. At block 76,094,506 it clears in one transaction with a 3.4% margin after repay (-271.87 bps on `0x3c2a`). Four of my live liquidations on Morpho Blue and Enosys Loans (`docs/execution-receipts.md`) landed inside this 107-minute window while Core #8 was still open.
  - **Iso_FXRP #6** (Nov 21, block 75,021,904, $53.5k `isoUSDT0 -> isoFXRP`): underwater at every sampled block (n=25) from block 75,020,723 to 75,021,903 (1,181 blocks / 20.7 minutes), max sampled shortfall $2,140.69. At block 75,020,723 it clears in one transaction with a 4.0% margin after repay (-326.72 bps on `0x686f`).
- **Residual bad debt:** $0.00 across all liquidated borrowers checked at block 77,075,000.
- **Incumbent routing baseline:** Dec 4 receipts (#2 and #10) show the primary allowlisted operator already splits across SparkDEX and Enosys. The single-pool rows below test V3+V2 depth limits, not a claim that the incumbent routes single-pool.

## Historical Fork Replays (`test/KineticForkProof.t.sol`)

All runs pin to the historical block with `vm.warp()`, mock only `AllowList.allowed(liquidator) == true` (plus a zero-mock test confirming AllowList rejection), flash-borrow `repayAmount` from Morpho Blue (0% fee), and verify surplus and cToken cash inflows via `USDT0.balanceOf` and V3 `slot0()` deltas. All figures are net of Kinetic's existing 3.0% `protocolSeizeShareMantissa`.

| Case | Block | Route (V3+V2 Ref) | Clears in one tx? | Debt repaid | Margin after repay (% of repaid) | Main pool price move | Gas |
|---|---:|---|---|---:|---:|---:|---:|
| #8 Core FLR onset (106.8m early) | 76,094,506 | Multi-venue (15/5/65/10/5) | Yes | $34,659 | 3.4% | -271.87 bps (`0x3c2a`) | 5,422,390 |
| #6 Iso_FXRP onset (20.7m early) | 75,020,723 | Multi-venue (50/10/40) | Yes | $53,602 | 4.0% | -326.72 bps (`0x686f`) | 4,258,805 |
| #10 Iso_FXRP | 76,048,108 | Single pool (`0x686f`) | Yes | $30,005 | 4.0% | -893.30 bps (`0x686f`) | 3,866,204 |
| #10 Iso_FXRP | 76,048,108 | Multi-venue (50/10/40) | Yes | $30,005 | 5.4% | -98.25 bps (`0x686f`) | 3,546,120 |
| #2 Iso_FXRP | 76,046,928 | Single pool (`0x686f`) | No (reverts) | $80,851 | -24.2% shortfall | N/A | Reverts |
| #2 Iso_FXRP | 76,046,928 | Multi-venue (50/10/40) | Yes | $80,851 | 3.2% | -1,194.67 bps (`0x686f`) | 9,307,270 |
| #4 Core FLR | 75,967,938 | Multi-venue (35/0/55/5/5) | Yes | $69,213 | 2.5% | -1,101.28 bps (`0x3c2a`) | 8,224,496 |

## Atomic Capacity Curve (`test/KineticCapacity.t.sol`, Block 77,075,000)

Reads Comptroller close factor (50%), liquidation incentive (10%), collateral factors (70.00% `Iso_FXRP`, 70.27% `Core FLR`), cToken `protocolSeizeShareMantissa` (3.0%, leaving a 6.70% net liquidator bonus / 6.28% break-even swap discount), and oracle prices on-chain, then sweeps debt sizes from $10k to $250k (`data/capacity-77075000.csv`, summary in `docs/risk-note.md`):

| Debt repaid | Iso_FXRP multi margin | Iso_FXRP single margin | Core FLR multi margin | Core FLR single margin |
|---:|---:|---:|---:|---:|
| $10,000 | +5.59% | +5.73% | +5.63% | +5.74% |
| $50,000 | +5.05% | +5.04% | +4.53% | +4.72% |
| $100,000 | +4.36% | +4.21% | +3.23% | +1.02% |
| $125,000 | +4.01% | +3.79% | +2.63% | -18.81% |
| $150,000 | +3.65% | +3.37% | +2.04% | -32.34% |
| $250,000 | +1.52% | +1.42% | -0.96% | -59.40% |

Note: these V3+V2 routes exclude SparkDEX V4 dynamic-fee pools, so the curve is a lower bound on single-tx capacity. Calm-day depth (block 77,075,000) is also much deeper than stress-day depth (Dec 4 case #2).

## Reproduce

Zero external dependencies (`forge install` is not needed). Point `FLARE_ARCHIVE_RPC` at any Flare Mainnet archive RPC:

```bash
export FLARE_ARCHIVE_RPC="<your-flare-archive-rpc-url>"
forge test -vv
```

Expected result (9 passed, 0 failed):

```text
Ran 2 tests for test/KineticCapacity.t.sol:KineticCapacityTest
[PASS] test_CapacityCurve_CoreFLR_Blk77075000()
[PASS] test_CapacityCurve_IsoFXRP_Blk77075000()

Ran 7 tests for test/KineticForkProof.t.sol:KineticForkProofTest
[PASS] test_AllowListEnforcement_RevertsUnauthorized()
[PASS] test_CoreFLR_Case4_MultiVenue()
[PASS] test_CoreFLR_Case8_EarlyOnsetLiquidation_106MinBeforeFill()
[PASS] test_IsoFXRP_Case2_SinglePoolReverts_MultiVenueClears()
[PASS] test_IsoFXRP_Case6_EarlyOnsetLiquidation_20MinBeforeFill()
[PASS] test_IsoFXRP_SinglePool_vs_MultiVenue_RefSplit()
[PASS] test_SafetyInvariants_UnauthorizedCallerAndCallback()
```

## Files

```text
flare-liquidation-research/
├── README.md
├── LICENSE
├── foundry.toml
├── src/
│   ├── IKineticLiquidator.sol       # Interfaces, plan structs, custom errors
│   └── ReferenceLiquidator.sol      # Minimal V3+V2 reference liquidator (Cancun transient storage)
├── test/
│   ├── KineticForkProof.t.sol       # Pinned Flare mainnet-fork replays (7 tests)
│   └── KineticCapacity.t.sol        # On-chain capacity curve sweep at blk 77,075,000 (2 tests)
├── data/
│   ├── historical-cases.csv         # Top 10 historical Kinetic fills with onset blocks and sample counts
│   └── capacity-77075000.csv        # Single-tx capacity sweep data for Iso_FXRP and Core FLR
└── docs/
    ├── risk-note.md                 # Market parameters, capacity bounds, and time-to-clear summary
    ├── methodology.md               # Sampling notes, balance-delta checks, caveats
    └── execution-receipts.md        # Public Flare Mainnet receipts (Morpho Blue & Enosys Loans)
```

## Contact

- Adrian (`Alboran Labs`): `adrian.alboran@proton.me`
- Signed EIP-191 `personal_sign` ownership proof for the disclosed Flare accounts is available on request.
