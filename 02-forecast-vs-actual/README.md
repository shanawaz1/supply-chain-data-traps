# Forecast vs actual: 98% right in total, wrong where it matters

**Question:** How accurate was the weekly store demand forecast over 12 weeks, and where was it wrong?
**Data:** DCPractice, a synthetic regional distribution centre (150 product lines, 1,800 weekly forecasts vs store orders, 7 Sep to 29 Nov 2026). Not a real retailer.
**Result:** In total the forecast was **1.8% low ("98.2% accurate")**. Line by line it missed **11.4%** of cases. The 20 biggest lines were forecast **7.2% too low in all 12 weeks** (14,184 cases), while seasonal lines were **36% too high** every week (5,282 cases). The two errors cancelled in the total.

> **Synthetic data.** Every number here comes from a database generated for practice. None of it describes a real retailer, supplier, product or warehouse, and none of it comes from any employer.

> **Checked:** every SQL result below was confirmed on SQL Server 2022, and DAX check query 1 matches it in Power BI Desktop (28 Dec 2026).

![The forecast was 98% right in total. Its 20 biggest lines were under every week.](images/forecast_hook.png)

## The question

A supply planning manager reviews the forecast every week. The usual KPI is one line: total forecast against total demand. Over 12 weeks that says 1.8% low, and no single week is worse than 5.1%. Green on the dashboard.

## Why the usual report is wrong

Totalling first lets the misses cancel. A line forecast 100 cases too high and another 100 too low add up to a perfect forecast. Here two groups cancel each other:

- The 20 biggest lines (by 12-week demand) are under-forecast by 7.2%, in **every one of the 12 weeks**. That is not bad luck, which would swap sides from week to week. It is bias, and on fast lines it turns into empty shelves.
- The 15 seasonal lines are over-forecast by 36%, also every week. That stock ends up sitting in the DC: they are the overstocked lines in [part 1](../01-stock-cover/).

Two of the empty frozen lines in part 1 (P0100 and P0105) are top 20 lines.

![Two errors cancelled each other out](images/forecast_why.png)

There is no single "accuracy". The same forecast gives three honest-looking answers:

| Method | Accuracy | What it does |
|---|---|---|
| Total vs total | 98.2% | Overs and unders cancel |
| Line by line, weighted by volume (WAPE) | 88.6% | Each line-week's miss without its sign, over total demand |
| Simple average of line errors (MAPE) | 84.1% | Every line-week gets equal say: a slow line missing 5 on 10 (50%) outweighs a fast line missing 50 on 1,000 (5%) |

Report WAPE for accuracy and bias by group for direction. Always say which one a number is.

## Data

- Database: DCPractice, built by [`../sql/01_setup_dcpractice.sql`](../sql/01_setup_dcpractice.sql).
- Tables used: `Forecasts` (1,800 rows: 150 lines x 12 weeks, made the week before), `DailyMovements` (store orders, summed to weeks), `Products`, `DimDate`.
- Actual = `cases_ordered_by_stores`, not `cases_shipped`. When the DC is empty it ships nothing, and the forecast would be blamed for a supply problem.
- No line has a zero-demand week (minimum 8 cases), so MAPE never divides by zero here. Real data often does; that is one more reason to prefer WAPE.

## Model (Power BI)

- `DimDate[date]` to `DailyMovements[movement_date]` and to `Forecasts[week_start]` (a Monday). `Products` to both facts.
- Slice by `DimDate[week_start]`, never by single days: a forecast covers a whole week.
- Calculated columns on `Products`: `demand_rank` (RANKX on 12-week demand) and `size_group` (Top 20 lines, Seasonal, Other 115).

## Queries and measures

[`forecast_vs_actual.sql`](forecast_vs_actual.sql) runs in order, in one query window.

| Step | What it does | Expected result |
|---|---|---|
| 0 | Profile | 1,800 rows, 12 weeks, forecast 464,914, demand 473,646 |
| 1 | Usual report: total vs total | -1.8%, "98.2% accurate" |
| 2 | Week by week, total level | between -5.1% and +0.5% |
| 3 | Line-level miss (WAPE) | 53,892 cases, 11.4%, accuracy 88.6% |
| 4 | Bias by group | Top 20 -7.2%, Seasonal +36.0%, Other +0.1% |
| 5 | Bias or bad luck, week by week | Top 20 negative 12 of 12; Seasonal positive 12 of 12 |
| 6 | Cost in cases | Top 20 -14,184; Seasonal +5,282 |
| 7 | MAPE | 15.9% |

[`forecast_vs_actual_measures.dax`](forecast_vs_actual_measures.dax) has `Forecast`, `Demand`, the usual `Forecast Error %` and `Accuracy (total level)`, the fix `Absolute Error` (SUMX over week x product), `WAPE %`, `Accuracy (line level)`, `Weeks Under-forecast`, `MAPE %`, and three check queries.

[`forecast_vs_actual.pbix`](forecast_vs_actual.pbix) is the Power BI file (Forecasts, DailyMovements, Products, DimDate; source `localhost\SQLEXPRESS`; 2 pages). [`forecast_vs_actual_pages.pdf`](forecast_vs_actual_pages.pdf) is the two pages as a PDF.

How the fix works, in one breath: for every product in every week, take forecast minus demand without the sign, add those up, and divide by total demand; then show the signed error by group to see which way it leans.

## Result

| | Usual report | Line by line |
|---|---|---|
| Accuracy | 98.2% | **88.6%** (WAPE) |
| Top 20 lines | not shown | **-7.2%, every week** |
| Seasonal lines | not shown | **+36.0%, every week** |

## How to spot this in other sectors

Any total built from items that miss in both directions: budget vs actual across cost centres, repairs target vs completed across trades, ad spend forecast across campaigns. If the total is close but the parts are not, measure the parts first (absolute error), then add up.

## Limitations

- Synthetic data. The bias is built in on purpose so the pattern is clear; real bias is usually smaller and noisier.
- Store orders are treated as true demand. Real store orders are themselves shaped by what stores expect the DC to have.
- One forecast horizon (one week ahead). Supply planning also looks at the lead-time horizon, which is longer for imported and seasonal lines.
- Accuracy here is 1 minus WAPE. Some teams use other definitions; agree one before comparing numbers.
