/* =====================================================================
   Forecast vs actual. The forecast was 98% right in total. Where was it wrong?
   Database: DCPractice (SYNTHETIC data, built for practice; not a real retailer).
   Build it first with sql/01_setup_dcpractice.sql.
   Run each step in order, in ONE query window (steps 1 to 7 share #fa).
   Every EXPECT below is the result from SQL Server 2022.
   ===================================================================== */
USE DCPractice;
GO
SET NOCOUNT ON;

/* ---------- Build #fa: forecast vs actual, one row per product per week ----------
   forecast_cases  the weekly forecast, made the week before
   demand          what stores ORDERED that week (actual demand)
   shipped         what the DC sent (capped by stock, so not true demand)
   size_group      Top 20 lines (by 12-week demand), Seasonal, or Other 115 */
DROP TABLE IF EXISTS #fa;
WITH actual AS (
    SELECT d.week_start, m.product_id,
           SUM(m.cases_ordered_by_stores) AS demand,
           SUM(m.cases_shipped)           AS shipped
    FROM dbo.DailyMovements m
    JOIN dbo.DimDate d ON d.[date] = m.movement_date
    GROUP BY d.week_start, m.product_id
),
ranked AS (
    SELECT product_id, RANK() OVER (ORDER BY SUM(demand) DESC, product_id) AS demand_rank
    FROM actual
    GROUP BY product_id
)
SELECT
    f.week_start, f.product_id, p.product_code, p.category,
    f.forecast_cases, a.demand, a.shipped, r.demand_rank,
    CASE WHEN r.demand_rank <= 20      THEN 'Top 20 lines'
         WHEN p.category = 'Seasonal'  THEN 'Seasonal'
         ELSE 'Other 115' END AS size_group
INTO #fa
FROM dbo.Forecasts f
JOIN dbo.Products p ON p.product_id = f.product_id
JOIN actual a       ON a.week_start = f.week_start AND a.product_id = f.product_id
JOIN ranked r       ON r.product_id = f.product_id;

/* ---------- STEP 0. Profile ----------
   EXPECT: rows 1800 (150 products x 12 weeks), weeks 12, forecast 464914, demand 473646,
   min_weekly_demand 8 (no line has a zero week, so no divide by zero later). */
SELECT
    COUNT(*)                    AS rows_,
    COUNT(DISTINCT week_start)  AS weeks,
    SUM(forecast_cases)         AS forecast,
    SUM(demand)                 AS demand,
    MIN(demand)                 AS min_weekly_demand
FROM #fa;

/* ---------- STEP 1. The USUAL report: total forecast vs total demand ----------
   EXPECT: forecast 464914, demand 473646, error_pct -1.8, accuracy_pct 98.2
   "The forecast is 98% accurate." Overs and unders cancel before anyone sees them. */
SELECT
    SUM(forecast_cases) AS forecast,
    SUM(demand)         AS demand,
    CAST(100.0 * (SUM(forecast_cases) - SUM(demand)) / SUM(demand) AS decimal(5,1))          AS error_pct,
    CAST(100.0 - 100.0 * ABS(SUM(forecast_cases) - SUM(demand)) / SUM(demand) AS decimal(5,1)) AS accuracy_pct
FROM #fa;

/* ---------- STEP 2. Week by week, still at total level ----------
   EXPECT: 12 rows, error between -5.1% (w/c 12 Oct) and +0.5% (w/c 23 Nov).
   Every week looks "within 5%". */
SELECT
    week_start,
    SUM(forecast_cases) AS forecast,
    SUM(demand)         AS demand,
    CAST(100.0 * (SUM(forecast_cases) - SUM(demand)) / SUM(demand) AS decimal(5,1)) AS error_pct
FROM #fa
GROUP BY week_start
ORDER BY week_start;

/* ---------- STEP 3. Measure the error line by line first ----------
   Weighted absolute error (WAPE): add up each line-week's miss, ignoring the sign,
   then divide by total demand. Big lines count more because they move more cases.
   EXPECT: abs_error 53892, wape_pct 11.4, accuracy_pct 88.6
   Same forecast. 1 case in 9 was in the wrong place, not 1 in 50. */
SELECT
    SUM(ABS(forecast_cases - demand))                                          AS abs_error,
    CAST(100.0 * SUM(ABS(forecast_cases - demand)) / SUM(demand) AS decimal(5,1))         AS wape_pct,
    CAST(100.0 - 100.0 * SUM(ABS(forecast_cases - demand)) / SUM(demand) AS decimal(5,1)) AS accuracy_pct
FROM #fa;

/* ---------- STEP 4. Bias: which way is it wrong, and for whom? ----------
   Bias = (forecast - demand) / demand. Negative = forecast too low.
   EXPECT: 3 rows.
     Other 115     115 lines  bias  +0.1  wape 11.0
     Seasonal       15 lines  bias +36.0  wape 36.9
     Top 20 lines   20 lines  bias  -7.2  wape  9.9
   The -1.8% total is +36% on seasonal and -7.2% on the biggest 20 lines, cancelling. */
SELECT
    size_group,
    COUNT(DISTINCT product_id) AS lines,
    SUM(forecast_cases)        AS forecast,
    SUM(demand)                AS demand,
    CAST(100.0 * (SUM(forecast_cases) - SUM(demand)) / SUM(demand) AS decimal(5,1))  AS bias_pct,
    CAST(100.0 * SUM(ABS(forecast_cases - demand)) / SUM(demand) AS decimal(5,1))    AS wape_pct
FROM #fa
GROUP BY size_group
ORDER BY size_group;

/* ---------- STEP 5. Is it bias or bad luck? Week by week per group ----------
   Random error swaps sign from week to week. Bias does not.
   EXPECT: 12 rows.
     top20_bias   negative in 12 of 12 weeks, from -3.0 (w/c 23 Nov) to -10.6 (w/c 12 Oct)
     seasonal_bias positive in 12 of 12 weeks, from +25.1 (w/c 7 Sep) to +39.8 (w/c 19 Oct)
     total_error  between -5.1 and +0.5 */
SELECT
    week_start,
    CAST(100.0 * (SUM(CASE WHEN size_group = 'Top 20 lines' THEN forecast_cases END)
                - SUM(CASE WHEN size_group = 'Top 20 lines' THEN demand END))
               / SUM(CASE WHEN size_group = 'Top 20 lines' THEN demand END) AS decimal(5,1)) AS top20_bias,
    CAST(100.0 * (SUM(CASE WHEN size_group = 'Seasonal' THEN forecast_cases END)
                - SUM(CASE WHEN size_group = 'Seasonal' THEN demand END))
               / SUM(CASE WHEN size_group = 'Seasonal' THEN demand END) AS decimal(5,1))     AS seasonal_bias,
    CAST(100.0 * (SUM(forecast_cases) - SUM(demand)) / SUM(demand) AS decimal(5,1))         AS total_error
FROM #fa
GROUP BY week_start
ORDER BY week_start;

/* ---------- STEP 6. What the bias cost in cases ----------
   EXPECT: 2 rows.
     Top 20 lines  forecast 183081  demand 197265  gap -14184 (cases stores wanted, not planned for)
     Seasonal      forecast 19935   demand 14653   gap  +5282 (cases planned that stores did not want)
   Post 1 links: P0100 and P0105, two of the empty frozen lines, are top 20 lines. */
SELECT
    size_group,
    SUM(forecast_cases)                  AS forecast,
    SUM(demand)                          AS demand,
    SUM(forecast_cases) - SUM(demand)    AS gap_cases
FROM #fa
WHERE size_group IN ('Top 20 lines', 'Seasonal')
GROUP BY size_group
ORDER BY size_group DESC;

/* ---------- STEP 7. A third answer: the simple average of line errors (MAPE) ----------
   MAPE averages each line-week's % error, so every line-week gets equal say whatever
   its size: a slow line missing 5 cases on 10 (50%) outweighs a fast line missing
   50 on 1,000 (5%), even though the fast line missed 10 times as many cases.
   EXPECT: mape_pct 15.9 (vs WAPE 11.4 and total 1.8).
   Three honest-looking numbers for one forecast. Always say which one you report. */
SELECT
    CAST(AVG(100.0 * ABS(forecast_cases - demand) / demand) AS decimal(5,1)) AS mape_pct
FROM #fa;
