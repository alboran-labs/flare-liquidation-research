// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

// =============================================================================
// EXPERIMENTAL RESEARCH REFERENCE - NOT FOR PRODUCTION DEPLOYMENT
// =============================================================================
// Public interfaces and execution plan definitions for Flare mainnet-fork
// liquidation benchmarks on Kinetic Market (Compound V2 architecture).
// Production execution would use a dedicated, verified, non-upgradeable
// contract scoped to Kinetic markets.
// =============================================================================

interface IERC20 {
    function balanceOf(address account) external view returns (uint256);
    function approve(address spender, uint256 value) external returns (bool);
    function transfer(address to, uint256 value) external returns (bool);
}

interface IWFLR is IERC20 {
    function deposit() external payable;
}

interface ICToken {
    function balanceOf(address account) external view returns (uint256);
    function protocolSeizeShareMantissa() external view returns (uint256);
    function liquidateBorrow(address borrower, uint256 repayAmount, address cTokenCollateral) external returns (uint256);
    function redeem(uint256 redeemTokens) external returns (uint256);
}

interface IPriceOracle {
    function getUnderlyingPrice(address cToken) external view returns (uint256);
}

interface IComptroller {
    function liquidateBorrowAllowed(
        address cTokenBorrowed,
        address cTokenCollateral,
        address liquidator,
        address borrower,
        uint256 repayAmount
    ) external returns (uint256);
    function closeFactorMantissa() external view returns (uint256);
    function liquidationIncentiveMantissa() external view returns (uint256);
    function oracle() external view returns (address);
    function markets(address cToken) external view returns (bool isListed, uint256 collateralFactorMantissa);
}

interface IMorphoFlashLoan {
    function flashLoan(address token, uint256 assets, bytes calldata data) external;
}

interface IUniswapV3Pool {
    function slot0() external view returns (
        uint160 sqrtPriceX96,
        int24 tick,
        uint16 observationIndex,
        uint16 observationCardinality,
        uint16 observationCardinalityNext,
        uint8 feeProtocol,
        bool unlocked
    );
    function swap(
        address recipient,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 sqrtPriceLimitX96,
        bytes calldata data
    ) external returns (int256 amount0, int256 amount1);
}

interface IUniswapV2Pair {
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
    function token0() external view returns (address);
    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata data) external;
}

interface IKineticLiquidator {
    enum Market {
        IsoFxrp, // isoUSDT0 debt -> isoFXRP collateral
        CoreFlr  // kUSDT0 debt -> kFLR collateral
    }

    /// @notice Multi-venue split across standard V3 and V2 pools (sums to 10_000 bps).
    struct ReferencePlan {
        Market market;
        address borrower;
        uint256 repayAmount;
        uint16 sparkDirectBps;   // Direct SparkDEX V3.1 pool (coll -> USDT0)
        uint16 enosysDirectBps;  // Direct Enosys V3 pool (coll -> USDT0)
        uint16 sparkTwoHopBps;   // SparkDEX V3.1 two-hop (coll -> bridge -> USDT0)
        uint16 enosysTwoHopBps;  // Enosys V3 two-hop (coll -> bridge -> USDT0)
        uint16 blazeV2Bps;       // Direct BlazeSwap V2 pair (coll -> USDT0)
        uint256 minSurplus;      // Minimum required USDT0 surplus after flash repayment
    }

    struct ExecutionResult {
        uint256 surplus;
    }

    event LiquidationExecuted(
        Market indexed market,
        address indexed borrower,
        uint256 repayAmount,
        uint256 surplus
    );

    error UnauthorizedCaller();
    error UnauthorizedCallback();
    error ReentrancyLocked();
    error InvalidSplitBps();
    error NonZeroStartBalance();
    error LiquidationFailed(uint256 errorCode);
    error RedeemFailed(uint256 errorCode);
    error ZeroCollateralSeized();
    error InsufficientOutput(uint256 actual, uint256 required);
    error ResidualCollateral(address token, uint256 balance);
    error PoolNotAllowlisted(address pool);
    error InvalidSwapDelta();

    function owner() external view returns (address);
    function executeLiquidation(ReferencePlan calldata plan) external returns (ExecutionResult memory);
}
