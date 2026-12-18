// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {
    IERC20,
    IWFLR,
    ICToken,
    IMorphoFlashLoan,
    IUniswapV3Pool,
    IUniswapV2Pair,
    IKineticLiquidator
} from "./IKineticLiquidator.sol";

// =============================================================================
// EXPERIMENTAL RESEARCH REFERENCE - NOT FOR PRODUCTION DEPLOYMENT
// =============================================================================
// Standalone, zero-dependency reference liquidator used for fork replays:
//   1. Zero-fee Morpho Blue flash-loan settlement on Flare Mainnet.
//   2. Sequential multi-venue collateral conversion across explicitly
//      allowlisted SparkDEX V3.1, Enosys V3, and BlazeSwap V2 pools.
//   3. Exact USDT0.balanceOf solvency assertions (no residual collateral).
//
// Production execution would use a dedicated, verified, non-upgradeable
// contract scoped to Kinetic markets and the operator key.
// =============================================================================
contract ReferenceLiquidator is IKineticLiquidator {
    uint256 private constant BPS_DENOM = 10_000;
    uint160 private constant MIN_SQRT_RATIO = 4295128740;
    uint160 private constant MAX_SQRT_RATIO = 1461446703485210103287273052203988822378723970341;

    // Flare Mainnet protocol and token constants (immutable)
    address public constant MORPHO    = 0xF4346F5132e810f80a28487a79c7559d9797E8B0;
    address public constant USDT0     = 0xe7cd86e13AC4309349F30B3435a9d337750fC82D;
    address public constant FXRP      = 0xAd552A648C74D49E10027AB8a618A3ad4901c5bE;
    address public constant WFLR      = 0x1D80c49BbBCd1C0911346656B529DF9E5c2F783d;

    // Kinetic Market cTokens
    address public constant ISO_USDT0 = 0xad7e7989796414c9572da9854DEb1B920724fd09;
    address public constant ISO_FXRP  = 0xD1b7A5eFa9bd88F291F7A4563a8f6185c0249CB3;
    address public constant K_USDT0   = 0x76809aBd690B77488Ffb5277e0a8300a7e77B779;
    address public constant K_FLR     = 0xb84F771305d10607Dd086B2f89712c0CeD379407;

    // Explicitly allowlisted standard V3 and V2 pools (SparkDEX V3.1, Enosys V3, BlazeSwap V2)
    address public constant SPARK_V3_FXRP_USDT0  = 0x686f53F0950Ef193C887527eC027E6A574A4DbE1;
    address public constant SPARK_V3_WFLR_FXRP   = 0xb4CB11a84CFbd8F6336Dc9417aC45c1F8E5B59E7;
    address public constant SPARK_V3_WFLR_USDT0  = 0x3C2a7B76795E58829FAAa034486D417dd0155162;

    address public constant ENOSYS_V3_FXRP_USDT0 = 0x88D46717b16619B37fa2DfD2F038DEFB4459F1F7;
    address public constant ENOSYS_V3_WFLR_FXRP  = 0x589689984a06E4640593eDec64e415c415940C7F;
    address public constant ENOSYS_V3_WFLR_USDT0 = 0x63873f0d7165689022FeEf1B77428DF357b33dcf;

    address public constant BLAZE_V2_FXRP_USDT0  = 0x3D6EFe2e110F13ea22231be6B01B428B38CafC92;
    address public constant BLAZE_V2_WFLR_USDT0  = 0x5eD30e42757E3edd2f898FbcA26Cd7c6f391Ae1C;

    address public immutable override owner;

    // Reentrancy, callback auth, and execution result state (EIP-1153 transient storage)
    uint256 private transient _lock;
    bool private transient _flashActive;
    address private transient _activeV3Pool;
    address private transient _activeTokenIn;
    bool private transient _activeZeroForOne;
    uint256 private transient _lastSurplus;

    modifier onlyOwner() {
        if (msg.sender != owner) revert UnauthorizedCaller();
        _;
    }

    modifier nonReentrant() {
        if (_lock != 0) revert ReentrancyLocked();
        _lock = 1;
        _;
        _lock = 0;
    }

    constructor() {
        owner = msg.sender;
    }

    /// @dev Receives native FLR when redeeming kFLR collateral.
    receive() external payable {}

    function isAllowlistedV3Pool(address pool) public pure returns (bool) {
        return pool == SPARK_V3_FXRP_USDT0
            || pool == SPARK_V3_WFLR_FXRP
            || pool == SPARK_V3_WFLR_USDT0
            || pool == ENOSYS_V3_FXRP_USDT0
            || pool == ENOSYS_V3_WFLR_FXRP
            || pool == ENOSYS_V3_WFLR_USDT0;
    }

    function isAllowlistedV2Pair(address pair) public pure returns (bool) {
        return pair == BLAZE_V2_FXRP_USDT0 || pair == BLAZE_V2_WFLR_USDT0;
    }

    /// @inheritdoc IKineticLiquidator
    function executeLiquidation(ReferencePlan calldata plan)
        external
        override
        nonReentrant
        onlyOwner
        returns (ExecutionResult memory res)
    {
        uint256 splitSum = uint256(plan.sparkDirectBps)
            + plan.enosysDirectBps
            + plan.sparkTwoHopBps
            + plan.enosysTwoHopBps
            + plan.blazeV2Bps;
        if (splitSum != BPS_DENOM) revert InvalidSplitBps();
        if (IERC20(USDT0).balanceOf(address(this)) != 0 || address(this).balance != 0) {
            revert NonZeroStartBalance();
        }

        _lastSurplus = 0;
        _flashActive = true;
        IMorphoFlashLoan(MORPHO).flashLoan(USDT0, plan.repayAmount, abi.encode(plan));
        _flashActive = false;

        res = ExecutionResult({surplus: _lastSurplus});
        _lastSurplus = 0;

        uint256 fxrpBal = IERC20(FXRP).balanceOf(address(this));
        if (fxrpBal != 0) revert ResidualCollateral(FXRP, fxrpBal);
        uint256 wflrBal = IERC20(WFLR).balanceOf(address(this));
        if (wflrBal != 0) revert ResidualCollateral(WFLR, wflrBal);

        uint256 remainingUsdt0 = IERC20(USDT0).balanceOf(address(this));
        if (remainingUsdt0 > 0) {
            require(IERC20(USDT0).transfer(owner, remainingUsdt0), "USDT0_TRANSFER");
        }

        emit LiquidationExecuted(
            plan.market,
            plan.borrower,
            plan.repayAmount,
            res.surplus
        );
    }

    /// @notice Morpho Blue flash-loan callback (gated to immutable MORPHO and active flag).
    function onMorphoFlashLoan(uint256 assets, bytes calldata data) external {
        if (msg.sender != MORPHO || !_flashActive) revert UnauthorizedCallback();

        ReferencePlan memory plan = abi.decode(data, (ReferencePlan));

        if (plan.market == Market.IsoFxrp) {
            _safeApprove(USDT0, ISO_USDT0, assets);
            uint256 liqErr = ICToken(ISO_USDT0).liquidateBorrow(plan.borrower, assets, ISO_FXRP);
            if (liqErr != 0) revert LiquidationFailed(liqErr);

            uint256 seized = ICToken(ISO_FXRP).balanceOf(address(this));
            if (seized == 0) revert ZeroCollateralSeized();
            uint256 redErr = ICToken(ISO_FXRP).redeem(seized);
            if (redErr != 0) revert RedeemFailed(redErr);

            uint256 fxrpColl = IERC20(FXRP).balanceOf(address(this));
            _convertFxrpToUsdt0(plan, fxrpColl);
        } else {
            _safeApprove(USDT0, K_USDT0, assets);
            uint256 liqErr = ICToken(K_USDT0).liquidateBorrow(plan.borrower, assets, K_FLR);
            if (liqErr != 0) revert LiquidationFailed(liqErr);

            uint256 seized = ICToken(K_FLR).balanceOf(address(this));
            if (seized == 0) revert ZeroCollateralSeized();
            uint256 redErr = ICToken(K_FLR).redeem(seized);
            if (redErr != 0) revert RedeemFailed(redErr);

            uint256 flrColl = address(this).balance;
            IWFLR(WFLR).deposit{value: flrColl}();
            _convertWflrToUsdt0(plan, flrColl);
        }

        // Exact USDT0.balanceOf solvency check
        uint256 usdtBal = IERC20(USDT0).balanceOf(address(this));
        if (usdtBal < assets + plan.minSurplus) {
            revert InsufficientOutput(usdtBal, assets + plan.minSurplus);
        }

        _lastSurplus = usdtBal - assets;

        // Authorize Morpho Blue to pull exact flash-loan principal
        _safeApprove(USDT0, MORPHO, assets);
    }

    function _safeApprove(address token, address spender, uint256 amount) internal {
        require(IERC20(token).approve(spender, amount), "APPROVE_FAILED");
    }

    function _convertFxrpToUsdt0(ReferencePlan memory p, uint256 total) internal {
        uint256 amtEnosysDirect = (total * p.enosysDirectBps) / BPS_DENOM;
        uint256 amtSparkTwoHop  = (total * p.sparkTwoHopBps)  / BPS_DENOM;
        uint256 amtEnosysTwoHop = (total * p.enosysTwoHopBps) / BPS_DENOM;
        uint256 amtBlazeV2      = (total * p.blazeV2Bps)      / BPS_DENOM;
        uint256 amtSparkDirect  = total - (amtEnosysDirect + amtSparkTwoHop + amtEnosysTwoHop + amtBlazeV2);

        if (amtSparkDirect > 0)  _swapV3(SPARK_V3_FXRP_USDT0, FXRP, true, amtSparkDirect);
        if (amtEnosysDirect > 0) _swapV3(ENOSYS_V3_FXRP_USDT0, FXRP, true, amtEnosysDirect);
        if (amtSparkTwoHop > 0) {
            uint256 wflrOut = _swapV3(SPARK_V3_WFLR_FXRP, FXRP, false, amtSparkTwoHop);
            _swapV3(SPARK_V3_WFLR_USDT0, WFLR, true, wflrOut);
        }
        if (amtEnosysTwoHop > 0) {
            uint256 wflrOut = _swapV3(ENOSYS_V3_WFLR_FXRP, FXRP, false, amtEnosysTwoHop);
            _swapV3(ENOSYS_V3_WFLR_USDT0, WFLR, true, wflrOut);
        }
        if (amtBlazeV2 > 0) _swapV2(BLAZE_V2_FXRP_USDT0, FXRP, USDT0, amtBlazeV2);
    }

    function _convertWflrToUsdt0(ReferencePlan memory p, uint256 total) internal {
        uint256 amtEnosysDirect = (total * p.enosysDirectBps) / BPS_DENOM;
        uint256 amtSparkTwoHop  = (total * p.sparkTwoHopBps)  / BPS_DENOM;
        uint256 amtEnosysTwoHop = (total * p.enosysTwoHopBps) / BPS_DENOM;
        uint256 amtBlazeV2      = (total * p.blazeV2Bps)      / BPS_DENOM;
        uint256 amtSparkDirect  = total - (amtEnosysDirect + amtSparkTwoHop + amtEnosysTwoHop + amtBlazeV2);

        if (amtSparkDirect > 0)  _swapV3(SPARK_V3_WFLR_USDT0, WFLR, true, amtSparkDirect);
        if (amtEnosysDirect > 0) _swapV3(ENOSYS_V3_WFLR_USDT0, WFLR, true, amtEnosysDirect);
        if (amtSparkTwoHop > 0) {
            uint256 fxrpOut = _swapV3(SPARK_V3_WFLR_FXRP, WFLR, true, amtSparkTwoHop);
            _swapV3(SPARK_V3_FXRP_USDT0, FXRP, true, fxrpOut);
        }
        if (amtEnosysTwoHop > 0) {
            uint256 fxrpOut = _swapV3(ENOSYS_V3_WFLR_FXRP, WFLR, true, amtEnosysTwoHop);
            _swapV3(ENOSYS_V3_FXRP_USDT0, FXRP, true, fxrpOut);
        }
        if (amtBlazeV2 > 0) _swapV2(BLAZE_V2_WFLR_USDT0, WFLR, USDT0, amtBlazeV2);
    }

    function _swapV3(address pool, address tokenIn, bool zeroForOne, uint256 amountIn) internal returns (uint256) {
        if (!isAllowlistedV3Pool(pool)) revert PoolNotAllowlisted(pool);

        _activeV3Pool = pool;
        _activeTokenIn = tokenIn;
        _activeZeroForOne = zeroForOne;

        (int256 amount0, int256 amount1) = IUniswapV3Pool(pool).swap(
            address(this),
            zeroForOne,
            int256(amountIn),
            zeroForOne ? MIN_SQRT_RATIO : MAX_SQRT_RATIO,
            ""
        );

        _activeV3Pool = address(0);
        _activeTokenIn = address(0);

        int256 outDelta = zeroForOne ? amount1 : amount0;
        if (outDelta >= 0) revert InvalidSwapDelta();
        return uint256(-outDelta);
    }

    function _swapV2(address pair, address tokenIn, address tokenOut, uint256 amountIn) internal returns (uint256) {
        if (!isAllowlistedV2Pair(pair)) revert PoolNotAllowlisted(pair);

        (uint112 r0, uint112 r1,) = IUniswapV2Pair(pair).getReserves();
        bool inIsToken0 = IUniswapV2Pair(pair).token0() == tokenIn;
        uint256 reserveIn = inIsToken0 ? uint256(r0) : uint256(r1);
        uint256 reserveOut = inIsToken0 ? uint256(r1) : uint256(r0);

        require(IERC20(tokenIn).transfer(pair, amountIn), "V2_TRANSFER");
        // BlazeSwap V2 standard 30 bps swap fee (9970 / 10_000)
        uint256 amountInWithFee = amountIn * 9970;
        uint256 amountOut = (amountInWithFee * reserveOut) / (reserveIn * 10_000 + amountInWithFee);
        if (amountOut == 0) revert InvalidSwapDelta();

        uint256 balBefore = IERC20(tokenOut).balanceOf(address(this));
        IUniswapV2Pair(pair).swap(
            inIsToken0 ? 0 : amountOut,
            inIsToken0 ? amountOut : 0,
            address(this),
            ""
        );
        return IERC20(tokenOut).balanceOf(address(this)) - balBefore;
    }

    function _settleV3Callback(int256 amount0Delta, int256 amount1Delta) internal {
        address pool = _activeV3Pool;
        if (pool == address(0) || msg.sender != pool) revert UnauthorizedCallback();
        int256 owed = _activeZeroForOne ? amount0Delta : amount1Delta;
        if (owed <= 0) revert InvalidSwapDelta();
        require(IERC20(_activeTokenIn).transfer(pool, uint256(owed)), "V3_PAY");
    }

    function uniswapV3SwapCallback(int256 amount0Delta, int256 amount1Delta, bytes calldata) external {
        _settleV3Callback(amount0Delta, amount1Delta);
    }

    function sparkdexV3SwapCallback(int256 amount0Delta, int256 amount1Delta, bytes calldata) external {
        _settleV3Callback(amount0Delta, amount1Delta);
    }

    function enosysdexV3SwapCallback(int256 amount0Delta, int256 amount1Delta, bytes calldata) external {
        _settleV3Callback(amount0Delta, amount1Delta);
    }
}
