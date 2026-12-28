# Stock cover: the DC has a week of stock, so why are stores short?

**Question:** On Sunday 29 Nov 2026, how much stock cover did the DC have, and which product lines will stores not get?
**Data:** DCPractice, a synthetic regional distribution centre (150 product lines, 20 suppliers, 12 weeks of daily stock and store orders). Not a real retailer.
**Result:** The usual report says **7.0 days of cover**. Line by line, **11 lines were empty** and **15 of 150 were short or at risk**. 14 of the 15 wait on 2 suppliers whose deliveries were 2 to 9 days late. Last week stores got **37%** of what they ordered on those lines.

> **Synthetic data.** Every number here comes from a database generated for practice. None of it describes a real retailer, supplier, product or warehouse, and none of it comes from any employer.

> **Checked:** every SQL result below was confirmed on SQL Server 2022, and all 3 DAX check queries match it in Power BI Desktop (25 Dec 2026).

![The DC had 7 days of stock. 11 product lines had none.](images/stock_cover_hook.png)

## The question

A replenishment manager asks on Monday morning: how much stock have we got, and is anything going to run out? The quick answer is one number, days of cover: total stock divided by average daily store demand. On 29 Nov that number is 7.0 days. A week of stock sounds safe.

## Why the usual report is wrong

Cover is a ratio of two totals. At DC level the 4 seasonal lines holding a month or more of stock sit in the same sum as the 11 lines holding nothing. Their surplus fills the hole, and the average says 7 days. Splitting by category does not fix it. Frozen shows 2.6 days, which looks low but not empty, yet 8 of its 20 lines have no stock at all.

The number that matters for stores is not "how many days on average" but "which lines run out before their next delivery lands". That is a line-level test, against each line's own purchase orders.

![14 of the 15 lines wait on 2 suppliers](images/stock_cover_why.png)

There is a second trap underneath. `closing_stock` is a level, a snapshot at the end of each day. Drag it onto a Power BI card and Power BI adds every day together: **3,084,103 cases** with no filter, or 253,603 for the last week. The DC held **39,752**. The same running-balance trap as [part 5 of the housing series](https://github.com/shanawaz1/housing-data-traps/tree/main/05-rent-arrears).

## Data

- Database: DCPractice, built by [`../sql/01_setup_dcpractice.sql`](../sql/01_setup_dcpractice.sql). Runs on SQL Server 2019 or later, including the free Express edition.
- Tables used: `DailyMovements` (12,600 rows: one per product per day, 7 Sep to 29 Nov 2026), `Products`, `Suppliers`, `PurchaseOrders`, `DimDate`.
- `closing_stock` checked as a true level: yesterday's stock + received - shipped = today's stock on all 12,450 rows after each product's first day (step 1).
- Demand is `cases_ordered_by_stores`, not `cases_shipped`. An empty line ships nothing, so using shipments would make its demand, and its risk, look like zero.

## Definitions

| Term | Meaning here |
|---|---|
| Stock | `closing_stock` on 29 Nov 2026 |
| Daily demand | Cases stores ordered over the last 28 days (2 to 29 Nov), divided by 28 |
| Cover (days) | Stock / daily demand |
| Next delivery | Earliest purchase order not yet received |
| At risk | Empty; or next delivery overdue; or no open order and cover shorter than the supplier lead time; or cover shorter than the days until the next delivery is due |

## Model (Power BI)

- `DimDate[date]` to `DailyMovements[movement_date]`, `Products` to `DailyMovements` and to `PurchaseOrders`, `Suppliers` to `Products`. All one to many, single direction.
- No relationship from `DimDate` to `PurchaseOrders`: a date slicer must not hide open orders.
- Calculated column `Products[lead_time_days] = RELATED(Suppliers[lead_time_days])`.
- Set `closing_stock` to **Don't summarize**.

## Queries and measures

[`stock_cover.sql`](stock_cover.sql) runs in order, in one query window. Each step states the result you should get.

| Step | What it does | Expected result |
|---|---|---|
| 0 | Profile the movements | 12,600 rows, 150 products, 7 Sep to 29 Nov 2026 |
| 1 | Prove `closing_stock` is a level | 12,450 rows checked, 0 break |
| 2 | Usual report: one DC cover number | 39,752 cases / 5,700.6 a day = **7.0 days** |
| 3 | Cover by category | Frozen 2.6, Seasonal 22.0 |
| 4 | Lines by cover band | 11 empty, 4 with 28+ days |
| 5 | Status of every line against its next delivery | Empty 11, overdue 3, no order 1, OK 135 |
| 6 | The 15 at-risk lines | P0100 first: empty, 90.5 cases a day, 9 days overdue |
| 7 | At-risk lines by supplier | Supplier 13: 10 lines; supplier 3: 4; demand at risk 363.0 a day (6.4%) |
| 8 | Proof stores are short, 23 to 29 Nov | At-risk lines: 902 of 2,461 cases shipped (36.7%); others 99.9% |
| 9 | Overstock | 4 seasonal lines, 2,050 cases, £48,286.55 |

[`stock_cover.pbix`](stock_cover.pbix) is the Power BI file (DailyMovements, Products, Suppliers, PurchaseOrders, DimDate; source `localhost\SQLEXPRESS`; 2 pages). [`stock_cover_pages.pdf`](stock_cover_pages.pdf) is the two pages as a PDF.

[`stock_cover_measures.dax`](stock_cover_measures.dax) has the wrong summed-stock measure, `Stock on Hand`, `Avg Daily Demand 28d`, `Cover Days`, `Next Due Date`, `Stock Status`, `Lines at Risk`, `Demand at Risk per Day`, `Overstock Value`, and three check queries for DAX query view with expected results.

How the fix works, in one breath: for each line, read its stock on the snapshot day, divide by 28-day store demand, then compare that cover with the date its next order is due; count the lines that run out first.

## Result

| | Usual report | Line by line |
|---|---|---|
| Stock cover | 7.0 days | 11 lines at 0 days, 4 lines at 28+ |
| Lines stores will miss | not shown | **15 of 150** (363 cases a day of demand) |
| Who to call | not shown | Supplier 13 (10 lines) and supplier 3 (4 lines) |
| Stock on hand card | 3,084,103 cases (summed) | **39,752 cases** |

## How to spot this in other sectors

Any average across items with very different positions hides the extremes: cover across product lines, average days to complete across repairs, average balance across accounts. If the decision is made per item (order more of this line, chase this supplier), the measure must be per item first and counted second.

## Limitations

- Synthetic data, one DC, one snapshot. Real replenishment uses forecast demand, not the last 28 days, and a target cover per line agreed with the business.
- "At risk" treats any overdue delivery as unreliable. A supplier with a confirmed new date would move a line back to OK.
- Cases only. Real cover is often measured in units, pallets or value, and chilled lines with short life need a maximum as well as a minimum.
- 28 days of demand includes the shortage week for the empty lines. Store orders keep coming in when the DC is empty here; in real life stores may stop ordering a line they know is out.
