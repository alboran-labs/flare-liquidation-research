# Public Flare Mainnet Execution Receipts

Live Flare Mainnet liquidation transactions run on my own account on Morpho Blue and Enosys Loans during the December 3-5, 2026 volatility window.

## Disclosed Execution Contracts

| Protocol | Executor Contract | Flare Explorer |
|---|---|---|
| Morpho Blue (Flare) | `0x4c42ae4ad1810746c8459d80a2b0b7717b9cca12` | [View Contract](https://flare-explorer.flare.network/address/0x4c42ae4ad1810746c8459d80a2b0b7717b9cca12) |
| Enosys Loans (Liquity V2 CDP) | `0x06684dc4421f8bA766271Fe8134398c82Aca36A4` | [View Contract](https://flare-explorer.flare.network/address/0x06684dc4421f8bA766271Fe8134398c82Aca36A4) |

## Transaction Sample (December 3-4, 2026)

Four of these transactions (blocks 76,094,552 to 76,095,432) landed during the 107-minute window while Kinetic Core case #8 remained open.

| Date (UTC) | Block | Protocol | Debt Cleared | Collateral Seized | Flare Explorer Receipt |
|---|---|---|---|---|---|
| 2026-12-03 09:38:07 | 75,974,625 | Enosys Loans | 14,979.16 CDP | 2,178,336.83 sFLR | [`0xb901685b...5759a57`](https://flare-explorer.flare.network/tx/0xb901685b9c0a4e5f006f9753819a7cbe7349e27bc1483a661e389b6fe5759a57) |
| 2026-12-04 07:52:16 | 76,046,850 | Enosys Loans | 3,762.69 CDP | 5,000.00 FXRP | [`0x50bc14b4...558acc9`](https://flare-explorer.flare.network/tx/0x50bc14b485509ec3a76b19e5b7b914f9134d1460e701ea61db173604f558acc9) |
| 2026-12-04 22:46:04 | 76,094,552 | Morpho Blue | 28,730.91 USDT0 | 41,083.41 FXRP | [`0x7897af7c...a40f2e4`](https://flare-explorer.flare.network/tx/0x7897af7c755f48fbfd059ceeb2cbe65b6a7acbc543c1a019bd5f03b3fa40f2e4) |
| 2026-12-04 22:46:30 | 76,094,558 | Enosys Loans | 2,335.76 CDP | 3,434.75 FXRP | [`0xfcda0ddb...2ccb60f3`](https://flare-explorer.flare.network/tx/0xfcda0ddbde928961b2702bf1d134b4e4e6a0370cb73653c12ecf80662ccb60f3) |
| 2026-12-04 22:47:48 | 76,094,599 | Morpho Blue | 23,126.74 USDT0 | 33,533.59 FXRP | [`0x7f3b3045...8d55e70`](https://flare-explorer.flare.network/tx/0x7f3b30455a732bbe8c36afd870b7be3317b5f4cf145f487288d244b068d55e70) |
| 2026-12-04 22:57:52 | 76,095,085 | Morpho Blue | 6,634.63 USDT0 | 2,104,825.90 WFLR | [`0x59332cfb...ac4a263`](https://flare-explorer.flare.network/tx/0x59332cfb4c6a1cd20c1ae2849dfc1f0ea8af83cb6a989227c498d9b5aac4a263) |
| 2026-12-04 23:04:49 | 76,095,432 | Enosys Loans | 329,821.56 CDP | 505,850.14 FXRP | [`0x5c8073fa...70d78cf5`](https://flare-explorer.flare.network/tx/0x5c8073faa9e7ba708428d245d2d2fb018aeea9e0e24a10ef4a97b58e70d78cf5) |

## Ownership Verification

A signed EIP-191 `personal_sign` message from the deployer EOA for both contracts is available on request (plain-text challenge bound to Kinetic, a nonce, and an expiry timestamp).
