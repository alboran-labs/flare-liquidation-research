// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {
    IERC20,
    IWFLR,
    ICToken,
    IComptroller,
    IPriceOracle,
    IUniswapV3Pool,
    IUniswapV2Pair
} from "../src/IKineticLiquidator.sol";

// =============================================================================
// Single-Transaction Atomic Liquidation Capacity Curve (Block 77,075,000)
// -----------------------------------------------------------------------------
// Reads Kinetic Comptroller parameters, cToken protocolSeizeShareMantissa, and
// oracle prices directly on-chain at the census end block (77,075,000).
// Sweeps debt repayment sizes from $10k to $250k through the same V3+V2 routes
// used in ReferenceLiquidator to find the size where execution discount exceeds
// the net liquidator incentive (lower bound, since SparkDEX V4 is excluded).
// =============================================================================

interface VmCap {
    function createSelectFork(string calldata urlOrAlias, uint256 blockNumber) external returns (uint256);
    function envString(string calldata name) external view returns (string memory);
    function prank(address msgSender) external;
    function deal(address who, uint256 newBalance) external;
    function warp(uint256 newTimestamp) external;
    function snapshotState() external returns (uint256);
    function revertToState(uint256 snapshotId) external returns (bool);
    function toString(uint256 value) external pure returns (string memory);
    function toString(int256 value) external pure returns (string memory);
}

library consoleCap {
    address private constant CONSOLE = 0x000000000000000000636F6e736F6c652e6c6f67;

    function log(string memory message) internal view {
        bytes memory payload = abi.encodeWithSignature("log(string)", message);
        address target = CONSOLE;
        assembly {
            pop(staticcall(gas(), target, add(payload, 32), mload(payload), 0, 0))
        }
    }
}

contract SwapProbe {
    uint256 private constant BPS_DENOM = 10_000;
    uint160 private constant MIN_SQRT_RATIO = 4295128740;
    uint160 private constant MAX_SQRT_RATIO = 1461446703485210103287273052203988822378723970341;

    address public constant USDT0 = 0xe7cd86e13AC4309349F30B3435a9d337750fC82D;
    address public constant FXRP  = 0xAd552A648C74D49E10027AB8a618A3ad4901c5bE;
    address public constant WFLR  = 0x1D80c49BbBCd1C0911346656B529DF9E5c2F783d;

    address public constant SPARK_V3_FXRP_USDT0  = 0x686f53F0950Ef193C887527eC027E6A574A4DbE1;
    address public constant SPARK_V3_WFLR_FXRP   = 0xb4CB11a84CFbd8F6336Dc9417aC45c1F8E5B59E7;
    address public constant SPARK_V3_WFLR_USDT0  = 0x3C2a7B76795E58829FAAa034486D417dd0155162;

    address public constant ENOSYS_V3_FXRP_USDT0 = 0x88D46717b16619B37fa2DfD2F038DEFB4459F1F7;
    address public constant ENOSYS_V3_WFLR_FXRP  = 0x589689984a06E4640593eDec64e415c415940C7F;
    address public constant ENOSYS_V3_WFLR_USDT0 = 0x63873f0d7165689022FeEf1B77428DF357b33dcf;

    address public constant BLAZE_V2_FXRP_USDT0  = 0x3D6EFe2e110F13ea22231be6B01B428B38CafC92;
    address public constant BLAZE_V2_WFLR_USDT0  = 0x5eD30e42757E3edd2f898FbcA26Cd7c6f391Ae1C;

    address private transient _activePool;
    address private transient _activeTokenIn;
    bool private transient _activeZeroForOne;

    function sellFxrp(
        uint256 total,
        uint16 enosysDirectBps,
        uint16 sparkTwoHopBps,
        uint16 enosysTwoHopBps,
        uint16 blazeV2Bps
    ) external returns (uint256 usdtOut) {
        uint256 pre = IERC20(USDT0).balanceOf(address(this));
        uint256 aEnosys = (total * enosysDirectBps) / BPS_DENOM;
        uint256 aSp2    = (total * sparkTwoHopBps)  / BPS_DENOM;
        uint256 aEn2    = (total * enosysTwoHopBps) / BPS_DENOM;
        uint256 aBlaze  = (total * blazeV2Bps)      / BPS_DENOM;
        uint256 aSpark  = total - (aEnosys + aSp2 + aEn2 + aBlaze);

        if (aSpark > 0)  _swapV3(SPARK_V3_FXRP_USDT0, FXRP, true, aSpark);
        if (aEnosys > 0) _swapV3(ENOSYS_V3_FXRP_USDT0, FXRP, true, aEnosys);
        if (aSp2 > 0) {
            uint256 w = _swapV3(SPARK_V3_WFLR_FXRP, FXRP, false, aSp2);
            if (w > 0) _swapV3(SPARK_V3_WFLR_USDT0, WFLR, true, w);
        }
        if (aEn2 > 0) {
            uint256 w = _swapV3(ENOSYS_V3_WFLR_FXRP, FXRP, false, aEn2);
            if (w > 0) _swapV3(ENOSYS_V3_WFLR_USDT0, WFLR, true, w);
        }
        if (aBlaze > 0) _swapV2(BLAZE_V2_FXRP_USDT0, FXRP, USDT0, aBlaze);

        usdtOut = IERC20(USDT0).balanceOf(address(this)) - pre;
    }

    function sellFlr(
        uint16 enosysDirectBps,
        uint16 sparkTwoHopBps,
        uint16 enosysTwoHopBps,
        uint16 blazeV2Bps
    ) external payable returns (uint256 usdtOut) {
        uint256 total = msg.value;
        IWFLR(WFLR).deposit{value: total}();

        uint256 pre = IERC20(USDT0).balanceOf(address(this));
        uint256 aEnosys = (total * enosysDirectBps) / BPS_DENOM;
        uint256 aSp2    = (total * sparkTwoHopBps)  / BPS_DENOM;
        uint256 aEn2    = (total * enosysTwoHopBps) / BPS_DENOM;
        uint256 aBlaze  = (total * blazeV2Bps)      / BPS_DENOM;
        uint256 aSpark  = total - (aEnosys + aSp2 + aEn2 + aBlaze);

        if (aSpark > 0)  _swapV3(SPARK_V3_WFLR_USDT0, WFLR, true, aSpark);
        if (aEnosys > 0) _swapV3(ENOSYS_V3_WFLR_USDT0, WFLR, true, aEnosys);
        if (aSp2 > 0) {
            uint256 f = _swapV3(SPARK_V3_WFLR_FXRP, WFLR, true, aSp2);
            if (f > 0) _swapV3(SPARK_V3_FXRP_USDT0, FXRP, true, f);
        }
        if (aEn2 > 0) {
            uint256 f = _swapV3(ENOSYS_V3_WFLR_FXRP, WFLR, true, aEn2);
            if (f > 0) _swapV3(ENOSYS_V3_FXRP_USDT0, FXRP, true, f);
        }
        if (aBlaze > 0) _swapV2(BLAZE_V2_WFLR_USDT0, WFLR, USDT0, aBlaze);

        usdtOut = IERC20(USDT0).balanceOf(address(this)) - pre;
    }

    function _swapV3(address pool, address tokenIn, bool zeroForOne, uint256 amountIn) internal returns (uint256) {
        _activePool = pool;
        _activeTokenIn = tokenIn;
        _activeZeroForOne = zeroForOne;
        (uint160 sp,,,,,,) = IUniswapV3Pool(pool).slot0();
        // Bound price excursion to ~19% (nearly 3x Kinetic's 6.7% net bonus) so empty-tick
        // scans stop quickly once a pool is already past liquidation break-even.
        uint160 limit = zeroForOne
            ? uint160((uint256(sp) * 90) / 100)
            : uint160((uint256(sp) * 111) / 100);
        if (zeroForOne && limit < MIN_SQRT_RATIO) limit = MIN_SQRT_RATIO;
        if (!zeroForOne && limit > MAX_SQRT_RATIO) limit = MAX_SQRT_RATIO;
        (int256 a0, int256 a1) = IUniswapV3Pool(pool).swap(
            address(this),
            zeroForOne,
            int256(amountIn),
            limit,
            ""
        );
        _activePool = address(0);
        _activeTokenIn = address(0);
        int256 outDelta = zeroForOne ? a1 : a0;
        if (outDelta >= 0) return 0;
        return uint256(-outDelta);
    }

    function _swapV2(address pair, address tokenIn, address tokenOut, uint256 amountIn) internal returns (uint256) {
        (uint112 r0, uint112 r1,) = IUniswapV2Pair(pair).getReserves();
        bool inIs0 = IUniswapV2Pair(pair).token0() == tokenIn;
        uint256 resIn = inIs0 ? uint256(r0) : uint256(r1);
        uint256 resOut = inIs0 ? uint256(r1) : uint256(r0);
        require(IERC20(tokenIn).transfer(pair, amountIn), "V2_XFER");
        uint256 inFee = amountIn * 9970;
        uint256 amtOut = (inFee * resOut) / (resIn * 10_000 + inFee);
        uint256 pre = IERC20(tokenOut).balanceOf(address(this));
        IUniswapV2Pair(pair).swap(inIs0 ? 0 : amtOut, inIs0 ? amtOut : 0, address(this), "");
        return IERC20(tokenOut).balanceOf(address(this)) - pre;
    }

    function _cb(int256 a0, int256 a1) internal {
        require(msg.sender == _activePool && _activePool != address(0), "BAD_CB");
        int256 owed = _activeZeroForOne ? a0 : a1;
        require(owed > 0, "BAD_OWED");
        require(IERC20(_activeTokenIn).transfer(msg.sender, uint256(owed)), "V3_PAY");
    }

    function uniswapV3SwapCallback(int256 a0, int256 a1, bytes calldata) external { _cb(a0, a1); }
    function sparkdexV3SwapCallback(int256 a0, int256 a1, bytes calldata) external { _cb(a0, a1); }
    function enosysdexV3SwapCallback(int256 a0, int256 a1, bytes calldata) external { _cb(a0, a1); }
}

contract KineticCapacityTest {
    VmCap private constant vm = VmCap(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 private constant SNAP_BLK = 77_075_000;
    uint256 private constant SNAP_TS  = 1_797_529_045;

    address private constant ISO_COMP  = 0x15F69897E6aEBE0463401345543C26d1Fd994abB;
    address private constant CORE_COMP = 0x8041680Fb73E1Fe5F851e76233DCDfA0f2D2D7c8;

    address private constant ISO_USDT0 = 0xad7e7989796414c9572da9854DEb1B920724fd09;
    address private constant ISO_FXRP  = 0xD1b7A5eFa9bd88F291F7A4563a8f6185c0249CB3;
    address private constant K_USDT0   = 0x76809aBd690B77488Ffb5277e0a8300a7e77B779;
    address private constant K_FLR     = 0xb84F771305d10607Dd086B2f89712c0CeD379407;

    address private constant FXRP       = 0xAd552A648C74D49E10027AB8a618A3ad4901c5bE;
    address private constant WFLR       = 0x1D80c49BbBCd1C0911346656B529DF9E5c2F783d;
    address private constant SPARK_FXRP = 0x686f53F0950Ef193C887527eC027E6A574A4DbE1;
    address private constant SPARK_WFLR = 0x3C2a7B76795E58829FAAa034486D417dd0155162;

    struct MarketCtx {
        uint256 debtPx;
        uint256 collPx;
        uint256 netSeizeMantissa;
    }

    struct ProbeOut {
        uint256 outMulti;
        uint256 outSingle;
        int256 impactMultiBps;
        uint256 gasMulti;
        uint256 residualColl;
    }

    function _bpsX100(uint160 preSqrt, uint160 postSqrt) internal pure returns (int256) {
        uint256 ratio = (uint256(postSqrt) * 1e9) / uint256(preSqrt);
        uint256 priceRatioScaled = (ratio * ratio) / 1e12;
        return int256(priceRatioScaled) - 1_000_000;
    }

    function _fmtSignedPct(int256 bps) internal pure returns (string memory) {
        bool neg = bps < 0;
        uint256 mag = neg ? uint256(-bps) : uint256(bps);
        uint256 whole = mag / 100;
        uint256 dec = mag % 100;
        string memory decStr = dec < 10 ? string.concat("0", vm.toString(dec)) : vm.toString(dec);
        return string.concat(neg ? "-" : "+", vm.toString(whole), ".", decStr, "%");
    }

    function _sizes() internal pure returns (uint256[8] memory s) {
        s[0] = 10_000e6;
        s[1] = 25_000e6;
        s[2] = 50_000e6;
        s[3] = 75_000e6;
        s[4] = 100_000e6;
        s[5] = 125_000e6;
        s[6] = 150_000e6;
        s[7] = 250_000e6;
    }

    function _logRow(
        string memory prefix,
        string memory impactLabel,
        uint256 repay,
        uint256 netSeizeMantissa,
        ProbeOut memory p
    ) internal view {
        uint256 oracleVal = (repay * netSeizeMantissa) / 1e18;
        int256 discBps = (int256(oracleVal) - int256(p.outMulti)) * 10_000 / int256(oracleVal);
        int256 marginMulti = (int256(p.outMulti) - int256(repay)) * 10_000 / int256(repay);
        int256 marginSingle = (int256(p.outSingle) - int256(repay)) * 10_000 / int256(repay);

        string memory part1 = string.concat(
            prefix, " repay=$", vm.toString(repay / 1e6),
            " multiOut=$", vm.toString(p.outMulti / 1e6),
            " disc=", _fmtSignedPct(discBps),
            " multiMargin=", _fmtSignedPct(marginMulti)
        );
        string memory part2 = string.concat(
            " singleMargin=", _fmtSignedPct(marginSingle),
            " ", impactLabel, "=", vm.toString(p.impactMultiBps), "bps",
            " gas=", vm.toString(p.gasMulti),
            p.residualColl > 0 ? " UNSOLD=YES" : "",
            p.outMulti > repay && p.residualColl == 0 ? " CLEARS=YES" : " CLEARS=NO"
        );
        consoleCap.log(string.concat(part1, part2));
    }

    function _probeFxrpSize(uint256 snap, uint256 collAmt) internal returns (ProbeOut memory p) {
        require(vm.revertToState(snap), "REVERT_SNAP");
        SwapProbe probe = new SwapProbe();
        vm.prank(ISO_FXRP);
        require(IERC20(FXRP).transfer(address(probe), collAmt), "FUND_FXRP");

        (uint160 preP,,,,,,) = IUniswapV3Pool(SPARK_FXRP).slot0();
        uint256 g0 = gasleft();
        p.outMulti = probe.sellFxrp(collAmt, 1_000, 4_000, 0, 0);
        p.gasMulti = g0 - gasleft();
        (uint160 postP,,,,,,) = IUniswapV3Pool(SPARK_FXRP).slot0();
        p.impactMultiBps = _bpsX100(preP, postP) / 100;
        p.residualColl = IERC20(FXRP).balanceOf(address(probe));

        require(vm.revertToState(snap), "REVERT_SNAP2");
        SwapProbe probeSingle = new SwapProbe();
        vm.prank(ISO_FXRP);
        require(IERC20(FXRP).transfer(address(probeSingle), collAmt), "FUND_FXRP_S");
        p.outSingle = probeSingle.sellFxrp(collAmt, 0, 0, 0, 0);
    }

    function _probeFlrSize(uint256 snap, uint256 collAmt) internal returns (ProbeOut memory p) {
        require(vm.revertToState(snap), "REVERT_SNAP");
        SwapProbe probe = new SwapProbe();
        vm.deal(address(this), collAmt);

        (uint160 preP,,,,,,) = IUniswapV3Pool(SPARK_WFLR).slot0();
        uint256 g0 = gasleft();
        // 1) Multi-venue V3+V2 (40% Spark direct / 55% Spark 2-hop / 5% Blaze V2)
        p.outMulti = probe.sellFlr{value: collAmt}(0, 5_500, 0, 500);
        p.gasMulti = g0 - gasleft();
        (uint160 postP,,,,,,) = IUniswapV3Pool(SPARK_WFLR).slot0();
        p.impactMultiBps = _bpsX100(preP, postP) / 100;
        p.residualColl = IERC20(WFLR).balanceOf(address(probe));

        require(vm.revertToState(snap), "REVERT_SNAP2");
        SwapProbe probeSingle = new SwapProbe();
        vm.deal(address(this), collAmt);
        p.outSingle = probeSingle.sellFlr{value: collAmt}(0, 0, 0, 0);
    }

    function _loadCtx(address compAddr, address debtCTok, address collCTok, string memory label)
        internal
        view
        returns (MarketCtx memory ctx)
    {
        IComptroller comp = IComptroller(compAddr);
        uint256 closeF = comp.closeFactorMantissa();
        uint256 liqInc = comp.liquidationIncentiveMantissa();
        (bool listed, uint256 collF) = comp.markets(collCTok);
        require(listed, "NOT_LISTED");
        uint256 seizeShare = ICToken(collCTok).protocolSeizeShareMantissa();
        IPriceOracle oracle = IPriceOracle(comp.oracle());
        ctx.debtPx = oracle.getUnderlyingPrice(debtCTok);
        ctx.collPx = oracle.getUnderlyingPrice(collCTok);
        ctx.netSeizeMantissa = (liqInc * (1e18 - seizeShare)) / 1e18;

        uint256 netBonusBps = (ctx.netSeizeMantissa - 1e18) / 1e14;
        string memory s1 = string.concat(
            label,
            " close=", vm.toString(closeF / 1e16), "%",
            " cf=", vm.toString(collF / 1e14), "bps"
        );
        string memory s2 = string.concat(
            " liqInc=", vm.toString(liqInc / 1e16), "%",
            " seizeShare=", vm.toString(seizeShare / 1e16), "%",
            " netBonus=", vm.toString(netBonusBps), "bps"
        );
        consoleCap.log(string.concat(s1, s2));
    }

    function test_CapacityCurve_IsoFXRP_Blk77075000() external {
        vm.createSelectFork(vm.envString("FLARE_ARCHIVE_RPC"), SNAP_BLK);
        vm.warp(SNAP_TS);

        MarketCtx memory ctx = _loadCtx(ISO_COMP, ISO_USDT0, ISO_FXRP, "ISO_FXRP_PARAMS");
        uint256[8] memory sizes = _sizes();
        uint256 snap = vm.snapshotState();

        for (uint256 i = 0; i < sizes.length; i++) {
            uint256 repay = sizes[i];
            uint256 collAmt = (((repay * ctx.debtPx) / ctx.collPx) * ctx.netSeizeMantissa) / 1e18;
            ProbeOut memory p = _probeFxrpSize(snap, collAmt);
            _logRow("CAP_ISO_FXRP", "impact686f", repay, ctx.netSeizeMantissa, p);
        }
    }

    function test_CapacityCurve_CoreFLR_Blk77075000() external {
        vm.createSelectFork(vm.envString("FLARE_ARCHIVE_RPC"), SNAP_BLK);
        vm.warp(SNAP_TS);

        MarketCtx memory ctx = _loadCtx(CORE_COMP, K_USDT0, K_FLR, "CORE_FLR_PARAMS");
        uint256[8] memory sizes = _sizes();
        uint256 snap = vm.snapshotState();

        for (uint256 i = 0; i < sizes.length; i++) {
            uint256 repay = sizes[i];
            uint256 collAmt = (((repay * ctx.debtPx) / ctx.collPx) * ctx.netSeizeMantissa) / 1e18;
            ProbeOut memory p = _probeFlrSize(snap, collAmt);
            _logRow("CAP_CORE_FLR", "impact3c2a", repay, ctx.netSeizeMantissa, p);
        }
    }
}
