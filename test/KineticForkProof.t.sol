// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {
    IERC20,
    ICToken,
    IComptroller,
    IUniswapV3Pool,
    IKineticLiquidator
} from "../src/IKineticLiquidator.sol";
import {ReferenceLiquidator} from "../src/ReferenceLiquidator.sol";

// =============================================================================
// Reproducible Flare Mainnet-Fork Verification Suite (Kinetic Market)
// -----------------------------------------------------------------------------
// - Zero external dependencies (runs out-of-the-box with `forge test -vv`).
// - Requires `FLARE_ARCHIVE_RPC` environment variable pointing to a Flare
//   Mainnet archive RPC endpoint.
// - ONLY mocked call (in execution tests): `AllowList.allowed(liquidator) == true`.
// - Every figure is measured via real ERC-20 `balanceOf` deltas and real
//   `slot0()` readings.
// =============================================================================

interface Vm {
    function createSelectFork(string calldata urlOrAlias, uint256 blockNumber) external returns (uint256);
    function envString(string calldata name) external view returns (string memory);
    function mockCall(address callee, bytes calldata data, bytes calldata returnData) external;
    function prank(address msgSender) external;
    function warp(uint256 newTimestamp) external;
    function expectRevert(bytes4 revertData) external;
    function snapshotState() external returns (uint256);
    function revertToState(uint256 snapshotId) external returns (bool);
    function toString(uint256 value) external pure returns (string memory);
    function toString(int256 value) external pure returns (string memory);
}

library console {
    address private constant CONSOLE = 0x000000000000000000636F6e736F6c652e6c6f67;

    function log(string memory message) internal view {
        bytes memory payload = abi.encodeWithSignature("log(string)", message);
        address target = CONSOLE;
        assembly {
            pop(staticcall(gas(), target, add(payload, 32), mload(payload), 0, 0))
        }
    }
}

contract KineticForkProofTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    // Verified Flare Mainnet Kinetic contracts
    address private constant ALLOW_LIST      = 0x5fa1B6Cdc8E46BfFEed066E1ECd92F90C663e8CC;
    address private constant ISO_COMPTROLLER = 0x15F69897E6aEBE0463401345543C26d1Fd994abB;
    address private constant ISO_USDT0       = 0xad7e7989796414c9572da9854DEb1B920724fd09;
    address private constant ISO_FXRP        = 0xD1b7A5eFa9bd88F291F7A4563a8f6185c0249CB3;
    address private constant K_USDT0         = 0x76809aBd690B77488Ffb5277e0a8300a7e77B779;

    address private constant USDT0           = 0xe7cd86e13AC4309349F30B3435a9d337750fC82D;
    address private constant SPARK_FXRP      = 0x686f53F0950Ef193C887527eC027E6A574A4DbE1;
    address private constant ENOSYS_FXRP     = 0x88D46717b16619B37fa2DfD2F038DEFB4459F1F7;
    address private constant SPARK_WFLR      = 0x3C2a7B76795E58829FAAa034486D417dd0155162;

    // Historical Case #10: Dec 4, 2026 ($29,968.47 Iso_FXRP, tx at blk 76,048,109)
    uint256 private constant CASE10_FORK_BLK = 76_048_108;
    uint256 private constant CASE10_TS       = 1_796_372_263;
    address private constant CASE10_BORROWER = 0x2F766AbD3faa749929633A76b7dE86707C5aeBdf;
    uint256 private constant CASE10_REPAY    = 30_004_779_788;

    // Historical Case #4: Dec 3, 2026 ($69,100.56 Core kUSDT0 -> kFLR, tx at blk 75,967,939)
    uint256 private constant CASE4_FORK_BLK  = 75_967_938;
    uint256 private constant CASE4_TS        = 1_796_283_164;
    address private constant CASE4_BORROWER  = 0x5D0CA3b33d0D915A0cEf127442d7a0ebcC3e9151;
    uint256 private constant CASE4_REPAY     = 69_213_373_095;

    // Historical Case #2: Dec 4, 2026 ($80,752.18 Iso_FXRP, tx at blk 76,046,929)
    uint256 private constant CASE2_FORK_BLK  = 76_046_928;
    uint256 private constant CASE2_TS        = 1_796_370_822;
    address private constant CASE2_BORROWER  = 0xbD10A197B856bC7883f3e43BdD992a7329c4f1C5;
    uint256 private constant CASE2_REPAY     = 80_850_818_404;

    // Historical Case #8: Dec 4-5, 2026 ($34,611.84 Core kUSDT0 -> kFLR, real tx at blk 76,099,813)
    // Crossed into shortfall at blk 76,094,506 (5,307 blks / 106.8 min before real fill)
    uint256 private constant CASE8_ONSET_BLK = 76_094_506;
    uint256 private constant CASE8_ONSET_TS  = 1_796_424_315;
    address private constant CASE8_BORROWER  = 0x5D0CA3b33d0D915A0cEf127442d7a0ebcC3e9151;
    uint256 private constant CASE8_REPAY     = 34_659_142_669; // 50% close factor at onset

    // Historical Case #6: Nov 21, 2026 ($53,505.42 Iso_FXRP, real tx at blk 75,021,904)
    // Underwater from blk 75,020,723 (1,181 blks / 20.7 min before real fill)
    uint256 private constant CASE6_ONSET_BLK = 75_020_723;
    uint256 private constant CASE6_ONSET_TS  = 1_795_232_534;
    address private constant CASE6_BORROWER  = 0xbD10A197B856bC7883f3e43BdD992a7329c4f1C5;
    uint256 private constant CASE6_REPAY     = 53_602_444_805; // matches historical fill size

    struct RunMetrics {
        uint256 surplus;
        uint256 ownerDelta;
        uint256 cTokenCashDelta;
        uint256 marginBps;
        int256 primaryImpactBpsX100;
        int24 preTick;
        int24 postTick;
        int256 secondaryImpactBpsX100;
        uint256 gasUsed;
    }

    function _archiveRpc() internal view returns (string memory) {
        return vm.envString("FLARE_ARCHIVE_RPC");
    }

    function _bpsX100(uint160 preSqrt, uint160 postSqrt) internal pure returns (int256) {
        uint256 ratio = (uint256(postSqrt) * 1e9) / uint256(preSqrt);
        uint256 priceRatioScaled = (ratio * ratio) / 1e12;
        return int256(priceRatioScaled) - 1_000_000;
    }

    function _fmtBps(int256 bpsX100) internal pure returns (string memory) {
        bool neg = bpsX100 < 0;
        uint256 mag = neg ? uint256(-bpsX100) : uint256(bpsX100);
        uint256 whole = mag / 100;
        uint256 dec = mag % 100;
        string memory decStr = dec < 10 ? string.concat("0", vm.toString(dec)) : vm.toString(dec);
        return string.concat(neg ? "-" : "+", vm.toString(whole), ".", decStr, "bps");
    }

    function _fmtPctFromBps(uint256 bps) internal pure returns (string memory) {
        uint256 whole = bps / 100;
        uint256 dec = (bps % 100) / 10;
        return string.concat(vm.toString(whole), ".", vm.toString(dec), "%");
    }

    function _fmtUsdt(uint256 raw) internal pure returns (string memory) {
        uint256 whole = raw / 1e6;
        uint256 cents = (raw % 1e6) / 1e4;
        string memory centStr = cents < 10 ? string.concat("0", vm.toString(cents)) : vm.toString(cents);
        return string.concat("$", vm.toString(whole), ".", centStr);
    }

    function _execOnCurrentFork(
        address primaryPool,
        address secondaryPool,
        IKineticLiquidator.ReferencePlan memory plan
    ) internal returns (RunMetrics memory m) {
        ReferenceLiquidator liq = new ReferenceLiquidator();
        vm.mockCall(ALLOW_LIST, abi.encodeWithSignature("allowed(address)", address(liq)), abi.encode(true));

        address debtCToken = plan.market == IKineticLiquidator.Market.IsoFxrp ? ISO_USDT0 : K_USDT0;

        uint160 prePrimary;
        (prePrimary, m.preTick,,,,,) = IUniswapV3Pool(primaryPool).slot0();
        uint160 preSecondary;
        if (secondaryPool != address(0)) {
            (preSecondary,,,,,,) = IUniswapV3Pool(secondaryPool).slot0();
        }

        uint256 ownerPre = IERC20(USDT0).balanceOf(address(this));
        uint256 cashPre = IERC20(USDT0).balanceOf(debtCToken);

        uint256 g0 = gasleft();
        IKineticLiquidator.ExecutionResult memory out = liq.executeLiquidation(plan);
        m.gasUsed = g0 - gasleft();

        uint160 postPrimary;
        (postPrimary, m.postTick,,,,,) = IUniswapV3Pool(primaryPool).slot0();
        m.primaryImpactBpsX100 = _bpsX100(prePrimary, postPrimary);

        if (secondaryPool != address(0)) {
            (uint160 postSecondary,,,,,,) = IUniswapV3Pool(secondaryPool).slot0();
            m.secondaryImpactBpsX100 = _bpsX100(preSecondary, postSecondary);
        }

        m.surplus = out.surplus;
        m.ownerDelta = IERC20(USDT0).balanceOf(address(this)) - ownerPre;
        m.cTokenCashDelta = IERC20(USDT0).balanceOf(debtCToken) - cashPre;
        m.marginBps = (m.surplus * 10_000) / plan.repayAmount;

        // Exact ERC-20 balanceOf accounting assertions
        require(m.ownerDelta == m.surplus, "OWNER_DELTA_MISMATCH");
        require(m.cTokenCashDelta == plan.repayAmount, "CTOK_CASH_MISMATCH");
    }

    function _expectSinglePoolInsolvent(
        string memory label,
        uint256 forkBlk,
        uint256 ts,
        IKineticLiquidator.Market market,
        address borrower,
        uint256 repayAmount
    ) internal {
        vm.createSelectFork(_archiveRpc(), forkBlk);
        vm.warp(ts);

        ReferenceLiquidator singleLiq = new ReferenceLiquidator();
        vm.mockCall(ALLOW_LIST, abi.encodeWithSignature("allowed(address)", address(singleLiq)), abi.encode(true));

        try singleLiq.executeLiquidation(
            IKineticLiquidator.ReferencePlan({
                market: market,
                borrower: borrower,
                repayAmount: repayAmount,
                sparkDirectBps: 10_000,
                enosysDirectBps: 0,
                sparkTwoHopBps: 0,
                enosysTwoHopBps: 0,
                blazeV2Bps: 0,
                minSurplus: 0
            })
        ) {
            revert("EXPECTED_SINGLE_POOL_INSOLVENT");
        } catch (bytes memory reason) {
            require(reason.length >= 68, "SHORT_REVERT_DATA");
            bytes4 sel;
            uint256 actualOut;
            uint256 requiredOut;
            assembly {
                sel := mload(add(reason, 32))
                actualOut := mload(add(reason, 36))
                requiredOut := mload(add(reason, 68))
            }
            require(sel == IKineticLiquidator.InsufficientOutput.selector, "WRONG_REVERT_SELECTOR");
            require(actualOut < requiredOut, "EXPECTED_SHORTFALL");
            console.log(string.concat(
                label, " SINGLE_POOL_REVERTED actual=", _fmtUsdt(actualOut),
                " required=", _fmtUsdt(requiredOut),
                " shortfall=-", _fmtUsdt(requiredOut - actualOut)
            ));
        }
    }

    // -------------------------------------------------------------------------
    // 1. AllowList Enforcement (Zero Mocks)
    // -------------------------------------------------------------------------
    function test_AllowListEnforcement_RevertsUnauthorized() external {
        vm.createSelectFork(_archiveRpc(), CASE10_FORK_BLK);
        vm.warp(CASE10_TS);

        uint256 compErr = IComptroller(ISO_COMPTROLLER).liquidateBorrowAllowed(
            ISO_USDT0,
            ISO_FXRP,
            address(this),
            CASE10_BORROWER,
            1e6
        );
        require(compErr == 1, "EXPECTED_UNAUTHORIZED");

        uint256 ctokErr = ICToken(ISO_USDT0).liquidateBorrow(CASE10_BORROWER, 1e6, ISO_FXRP);
        require(ctokErr != 0, "EXPECTED_CTOKEN_REJECT");

        console.log(string.concat(
            "ALLOWLIST_ENFORCED compErr=", vm.toString(compErr),
            " cTokenErr=", vm.toString(ctokErr)
        ));
    }

    // -------------------------------------------------------------------------
    // 2. Iso_FXRP (#10, $30k): Single-Pool 0x686f vs Pure V3+V2 Multi-Venue
    // -------------------------------------------------------------------------
    function test_IsoFXRP_SinglePool_vs_MultiVenue_RefSplit() external {
        vm.createSelectFork(_archiveRpc(), CASE10_FORK_BLK);
        vm.warp(CASE10_TS);
        uint256 snap = vm.snapshotState();

        RunMetrics memory singleM = _execOnCurrentFork(
            SPARK_FXRP,
            ENOSYS_FXRP,
            IKineticLiquidator.ReferencePlan({
                market: IKineticLiquidator.Market.IsoFxrp,
                borrower: CASE10_BORROWER,
                repayAmount: CASE10_REPAY,
                sparkDirectBps: 10_000,
                enosysDirectBps: 0,
                sparkTwoHopBps: 0,
                enosysTwoHopBps: 0,
                blazeV2Bps: 0,
                minSurplus: 1
            })
        );

        require(vm.revertToState(snap), "SNAP_REVERT");

        RunMetrics memory multiM = _execOnCurrentFork(
            SPARK_FXRP,
            ENOSYS_FXRP,
            IKineticLiquidator.ReferencePlan({
                market: IKineticLiquidator.Market.IsoFxrp,
                borrower: CASE10_BORROWER,
                repayAmount: CASE10_REPAY,
                sparkDirectBps: 5_000,
                enosysDirectBps: 1_000,
                sparkTwoHopBps: 4_000,
                enosysTwoHopBps: 0,
                blazeV2Bps: 0,
                minSurplus: 1
            })
        );

        require(multiM.surplus > singleM.surplus, "EXPECTED_HIGHER_OUTPUT");
        require(multiM.primaryImpactBpsX100 > singleM.primaryImpactBpsX100, "EXPECTED_LOWER_IMPACT");

        console.log(string.concat(
            "CASE10_SINGLE surplus=", _fmtUsdt(singleM.surplus),
            " margin=", _fmtPctFromBps(singleM.marginBps),
            " 0x686f=", _fmtBps(singleM.primaryImpactBpsX100),
            " tick=", vm.toString(int256(singleM.preTick)), "->", vm.toString(int256(singleM.postTick)),
            " gas=", vm.toString(singleM.gasUsed)
        ));
        console.log(string.concat(
            "CASE10_MULTI_V3 surplus=", _fmtUsdt(multiM.surplus),
            " margin=", _fmtPctFromBps(multiM.marginBps),
            " 0x686f=", _fmtBps(multiM.primaryImpactBpsX100),
            " tick=", vm.toString(int256(multiM.preTick)), "->", vm.toString(int256(multiM.postTick)),
            " 0x88d4=", _fmtBps(multiM.secondaryImpactBpsX100),
            " gas=", vm.toString(multiM.gasUsed)
        ));
        console.log(string.concat(
            "CASE10_DELTA gain=", _fmtUsdt(multiM.surplus - singleM.surplus),
            " impactSaved=", _fmtBps(multiM.primaryImpactBpsX100 - singleM.primaryImpactBpsX100)
        ));
    }

    // -------------------------------------------------------------------------
    // 3. Iso_FXRP (#2, $80.8k): Single-Pool Reverts vs Multi-Venue Clears
    // -------------------------------------------------------------------------
    function test_IsoFXRP_Case2_SinglePoolReverts_MultiVenueClears() external {
        _expectSinglePoolInsolvent(
            "CASE2_ISO",
            CASE2_FORK_BLK,
            CASE2_TS,
            IKineticLiquidator.Market.IsoFxrp,
            CASE2_BORROWER,
            CASE2_REPAY
        );

        vm.createSelectFork(_archiveRpc(), CASE2_FORK_BLK);
        vm.warp(CASE2_TS);

        RunMetrics memory m = _execOnCurrentFork(
            SPARK_FXRP,
            ENOSYS_FXRP,
            IKineticLiquidator.ReferencePlan({
                market: IKineticLiquidator.Market.IsoFxrp,
                borrower: CASE2_BORROWER,
                repayAmount: CASE2_REPAY,
                sparkDirectBps: 5_000,
                enosysDirectBps: 1_000,
                sparkTwoHopBps: 4_000,
                enosysTwoHopBps: 0,
                blazeV2Bps: 0,
                minSurplus: 1
            })
        );

        console.log(string.concat(
            "CASE2_ISO_MULTI surplus=", _fmtUsdt(m.surplus),
            " margin=", _fmtPctFromBps(m.marginBps),
            " 0x686f=", _fmtBps(m.primaryImpactBpsX100),
            " 0x88d4=", _fmtBps(m.secondaryImpactBpsX100),
            " gas=", vm.toString(m.gasUsed)
        ));
    }

    // -------------------------------------------------------------------------
    // 4. Core kUSDT0 -> kFLR (#4, $69.1k): Multi-Venue V3+V2
    // -------------------------------------------------------------------------
    function test_CoreFLR_Case4_MultiVenue() external {
        vm.createSelectFork(_archiveRpc(), CASE4_FORK_BLK);
        vm.warp(CASE4_TS);

        RunMetrics memory m = _execOnCurrentFork(
            SPARK_WFLR,
            address(0),
            IKineticLiquidator.ReferencePlan({
                market: IKineticLiquidator.Market.CoreFlr,
                borrower: CASE4_BORROWER,
                repayAmount: CASE4_REPAY,
                sparkDirectBps: 3_500,
                enosysDirectBps: 0,
                sparkTwoHopBps: 5_500,
                enosysTwoHopBps: 500,
                blazeV2Bps: 500,
                minSurplus: 1
            })
        );

        console.log(string.concat(
            "CASE4_CORE_MULTI surplus=", _fmtUsdt(m.surplus),
            " margin=", _fmtPctFromBps(m.marginBps),
            " 0x3c2a=", _fmtBps(m.primaryImpactBpsX100),
            " tick=", vm.toString(int256(m.preTick)), "->", vm.toString(int256(m.postTick)),
            " gas=", vm.toString(m.gasUsed)
        ));
    }

    // -------------------------------------------------------------------------
    // 5. Safety Invariants: Unauthorized Caller, Callbacks & Input Validation
    // -------------------------------------------------------------------------
    function test_SafetyInvariants_UnauthorizedCallerAndCallback() external {
        ReferenceLiquidator liq = new ReferenceLiquidator();

        IKineticLiquidator.ReferencePlan memory dummyPlan = IKineticLiquidator.ReferencePlan({
            market: IKineticLiquidator.Market.IsoFxrp,
            borrower: CASE10_BORROWER,
            repayAmount: 1e6,
            sparkDirectBps: 10_000,
            enosysDirectBps: 0,
            sparkTwoHopBps: 0,
            enosysTwoHopBps: 0,
            blazeV2Bps: 0,
            minSurplus: 0
        });

        // 1. Non-owner caller reverts
        vm.prank(address(0xBEEF));
        vm.expectRevert(IKineticLiquidator.UnauthorizedCaller.selector);
        liq.executeLiquidation(dummyPlan);

        // 2. Non-Morpho flash-loan callback reverts
        vm.prank(address(0xBEEF));
        vm.expectRevert(IKineticLiquidator.UnauthorizedCallback.selector);
        liq.onMorphoFlashLoan(1e6, abi.encode(dummyPlan));

        // 3. Morpho calling outside an active executeLiquidation reverts
        vm.prank(liq.MORPHO());
        vm.expectRevert(IKineticLiquidator.UnauthorizedCallback.selector);
        liq.onMorphoFlashLoan(1e6, abi.encode(dummyPlan));

        // 4. Unsolicited V3 swap callbacks revert
        vm.prank(SPARK_FXRP);
        vm.expectRevert(IKineticLiquidator.UnauthorizedCallback.selector);
        liq.uniswapV3SwapCallback(1, -1, "");

        vm.prank(SPARK_FXRP);
        vm.expectRevert(IKineticLiquidator.UnauthorizedCallback.selector);
        liq.sparkdexV3SwapCallback(1, -1, "");

        vm.prank(ENOSYS_FXRP);
        vm.expectRevert(IKineticLiquidator.UnauthorizedCallback.selector);
        liq.enosysdexV3SwapCallback(1, -1, "");

        // 5. Invalid split sum (!= 10_000) reverts
        dummyPlan.sparkDirectBps = 9_999;
        vm.expectRevert(IKineticLiquidator.InvalidSplitBps.selector);
        liq.executeLiquidation(dummyPlan);

        console.log("SAFETY_INVARIANTS_VERIFIED checks=7/7");
    }

    // -------------------------------------------------------------------------
    // 6. Core kUSDT0 -> kFLR (#8): Early Clearance at Onset Block
    //    (blk 76,094,506 -- 5,307 blocks / 106.8 minutes before real mainnet tx)
    // -------------------------------------------------------------------------
    function test_CoreFLR_Case8_EarlyOnsetLiquidation_106MinBeforeFill() external {
        vm.createSelectFork(_archiveRpc(), CASE8_ONSET_BLK);
        vm.warp(CASE8_ONSET_TS + 1);

        RunMetrics memory m = _execOnCurrentFork(
            SPARK_WFLR,
            address(0),
            IKineticLiquidator.ReferencePlan({
                market: IKineticLiquidator.Market.CoreFlr,
                borrower: CASE8_BORROWER,
                repayAmount: CASE8_REPAY,
                sparkDirectBps: 1_500,
                enosysDirectBps: 500,
                sparkTwoHopBps: 6_500,
                enosysTwoHopBps: 1_000,
                blazeV2Bps: 500,
                minSurplus: 1
            })
        );

        require(m.surplus > 0, "EXPECTED_PROFITABLE_AT_ONSET");

        console.log(string.concat(
            "CASE8_ONSET_BLK76094506 surplus=", _fmtUsdt(m.surplus),
            " margin=", _fmtPctFromBps(m.marginBps),
            " 0x3c2a=", _fmtBps(m.primaryImpactBpsX100),
            " tick=", vm.toString(int256(m.preTick)), "->", vm.toString(int256(m.postTick)),
            " gas=", vm.toString(m.gasUsed)
        ));
    }

    // -------------------------------------------------------------------------
    // 7. Iso_FXRP (#6): Early Clearance at Onset Block
    //    (blk 75,020,723 -- 1,181 blocks / 20.7 minutes before real mainnet tx)
    // -------------------------------------------------------------------------
    function test_IsoFXRP_Case6_EarlyOnsetLiquidation_20MinBeforeFill() external {
        vm.createSelectFork(_archiveRpc(), CASE6_ONSET_BLK);
        vm.warp(CASE6_ONSET_TS + 1);

        RunMetrics memory m = _execOnCurrentFork(
            SPARK_FXRP,
            ENOSYS_FXRP,
            IKineticLiquidator.ReferencePlan({
                market: IKineticLiquidator.Market.IsoFxrp,
                borrower: CASE6_BORROWER,
                repayAmount: CASE6_REPAY,
                sparkDirectBps: 5_000,
                enosysDirectBps: 1_000,
                sparkTwoHopBps: 4_000,
                enosysTwoHopBps: 0,
                blazeV2Bps: 0,
                minSurplus: 1
            })
        );

        require(m.surplus > 0, "EXPECTED_PROFITABLE_AT_ONSET");

        console.log(string.concat(
            "CASE6_ONSET_BLK75020723 surplus=", _fmtUsdt(m.surplus),
            " margin=", _fmtPctFromBps(m.marginBps),
            " 0x686f=", _fmtBps(m.primaryImpactBpsX100),
            " 0x88d4=", _fmtBps(m.secondaryImpactBpsX100),
            " gas=", vm.toString(m.gasUsed)
        ));
    }
}
