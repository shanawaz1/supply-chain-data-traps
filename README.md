# Supply chain data traps

**Question:** Where do common stock, forecast and supplier reports give a replenishment or supply planning team the wrong answer, and what is the fix?
**Data:** DCPractice, a synthetic SQL Server database of one regional distribution centre (150 product lines, 20 suppliers, 12 weeks: 7 Sep to 29 Nov 2026).
**Result so far:** The usual report said the DC had 7.0 days of stock; 11 lines had none. [See stock cover.](01-stock-cover/) The forecast looked 98.2% accurate while its 20 biggest lines were under-forecast every week. [See forecast vs actual.](02-forecast-vs-actual/) A supplier scored 100% on time in a week when half its deliveries were late. [See supplier lead time.](03-supplier-lead-time/)

> **Synthetic data.** Every row was generated for practice by [`tools/generate_dcpractice.py`](tools/generate_dcpractice.py). None of it describes a real retailer, supplier, product, store or warehouse, and none of it comes from any employer.

## Parts

| Part | Business problem | Finding | Folder |
|---|---|---|---|
| 1 | Stock cover | 7.0 days of cover at DC level; 15 of 150 lines empty or at risk | [01-stock-cover](01-stock-cover/) |
| 2 | Forecast vs actual | 98.2% accurate in total, 88.6% line by line; top 20 lines -7.2% every week | [02-forecast-vs-actual](02-forecast-vs-actual/) |
| 3 | Supplier lead time | Supplier 13: 100% on time by week received, 50% by week due | [03-supplier-lead-time](03-supplier-lead-time/) |

The three parts tell one story. Seasonal lines were over-forecast (part 2), so they sit on a month of stock and lift the DC average (part 1). Two suppliers stopped delivering (part 3), so 11 lines ran empty, and the usual on-time report never saw it.

## Build the database

1. Open [`sql/01_setup_dcpractice.sql`](sql/01_setup_dcpractice.sql) in SQL Server Management Studio.
2. Connect to any SQL Server 2019 or later instance, including the free Express edition.
3. Run the whole file (F5). It takes a few seconds.
4. Check the row counts:

| Table | Rows | Grain |
|---|---|---|
| Suppliers | 20 | one per supplier, with promised lead time |
| Products | 150 | one per product line (Ambient, Chilled, Frozen, Household, Seasonal) |
| DailyMovements | 12,600 | one per product per day: received, ordered by stores, shipped, closing stock |
| PurchaseOrders | 1,623 | one per order to a supplier: ordered, due, received |
| Forecasts | 1,800 | one per product per week, made the week before |
| VolumePlan | 84 | one per day: planned cases out (kept for a later part) |
| DimDate | 184 | 1 Aug 2026 to 31 Jan 2027, with week_start (Monday) |

To rebuild the script from scratch: `python tools/generate_dcpractice.py` (Python 3, no packages needed). It is seeded, so it writes the same file every time.

## Repo layout

```
sql/                     setup script that builds DCPractice
tools/                   the seeded Python generator behind the setup script
01-stock-cover/          stock cover vs line-level risk: SQL, DAX, README, images
02-forecast-vs-actual/   forecast accuracy and bias: SQL, DAX, README, images
03-supplier-lead-time/   on time by due date vs received date: SQL, DAX, README, images
```

Each part has its own README with the question, data, model, queries and measures, result and limitations, and the result you should get from every query.

Season 1 of the series, on housing data, is in [housing-data-traps](https://github.com/shanawaz1/housing-data-traps).
