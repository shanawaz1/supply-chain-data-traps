# Supplier lead time: 100% on time, and half the deliveries never came

**Question:** How reliable were suppliers in November 2026, and does the usual on-time report show it?
**Data:** DCPractice, a synthetic regional distribution centre (1,623 purchase orders from 20 suppliers, 7 Sep to 29 Nov 2026). Not a real retailer.
**Result:** In the week of 16 Nov the usual report scored supplier 13 at **100% on time (5 of 5)**. Judged by the week orders were due, it was **50% (5 of 10)**, and 4 orders never arrived. Over November: **92.3% vs 63.2%**. 16 open orders, 2 to 9 days overdue, appear in no week of the usual report at all.

> **Synthetic data.** Every number here comes from a database generated for practice. None of it describes a real retailer, supplier, product or warehouse, and none of it comes from any employer.

> **Checked:** every SQL result below was confirmed on SQL Server 2022, and DAX check queries 1 and 2 match it in Power BI Desktop (29 Dec 2026).

![Supplier 13: 100% on time, w/c 16 Nov. Half its deliveries due that week were late.](images/lead_time_hook.png)

## The question

Every purchase order has three dates: when it was ordered, when it was due (order date + the supplier's promised lead time) and when it arrived. A supplier review asks: how many deliveries were on time, and how long does each supplier really take?

## Why the usual report is wrong

The usual report starts from the goods-in log: deliveries booked in this week, and whether each was on time. In Power BI that is the active relationship from the date table to `received_date`.

An order that never arrives has no received date. It is in no week, so it is never counted as late. The worse a supplier gets, the fewer of its late orders the report can see. Supplier 13 stopped delivering on 20 Nov, and its score for the week of 16 Nov was perfect.

The fix is to judge each order in the week it was **due**. An order due before today is on time only if it arrived on or before its due date; if it is still open, it is late. In Power BI that is `USERELATIONSHIP` to the inactive `due_date` relationship: the same two-dates trap as [part 2 of the housing series](https://github.com/shanawaz1/housing-data-traps/tree/main/02-two-dates).

![16 orders never arrived](images/lead_time_why.png)

Average lead time has the same blind spot. Over orders received in November, supplier 13 averages 4.4 days against a promised 4: fine. Counting the open orders' days so far, it is at least 5.9 days and still rising.

These 16 open orders are behind 14 of the 15 lines at risk in [part 1](../01-stock-cover/).

## Data

- Database: DCPractice, built by [`../sql/01_setup_dcpractice.sql`](../sql/01_setup_dcpractice.sql).
- Table used: `PurchaseOrders` (1,623 orders; 1,513 received, 110 still open on 29 Nov, 16 of them overdue), `Suppliers`, `Products`, `DimDate`.
- `due_date` = `order_date` + the supplier's `lead_time_days`. "On time" = received on or before the due date.
- Orders due on 29 Nov itself are left out: they are not late yet.

## Model (Power BI)

- `DimDate[date]` to `PurchaseOrders[received_date]`: active (the usual view).
- `DimDate[date]` to `PurchaseOrders[due_date]`: inactive, switched on inside measures with `USERELATIONSHIP`.
- `Suppliers` to `PurchaseOrders`: one to many.
- DAX gotcha: a blank `received_date <= due_date` is TRUE, because blank sorts as the earliest date. Every on-time test needs `NOT ISBLANK(received_date)` first, or open orders count as on time.

## Queries and measures

[`supplier_lead_time.sql`](supplier_lead_time.sql) runs in order, in one query window.

| Step | What it does | Expected result |
|---|---|---|
| 0 | Profile | 1,623 orders, 1,513 received, 110 open, 16 overdue |
| 1 | Usual: supplier 13 by week received | w/c 16 Nov: 5 of 5, 100% |
| 2 | Fix: supplier 13 by week due | w/c 16 Nov: 5 of 10, 50%, 4 not arrived; w/c 23 Nov: 0 of 8 |
| 3 | November, both ways | Supplier 13: 92.3% vs 63.2%; supplier 3: 91.7% vs 68.8%; other 18: 96.5% both |
| 4 | Average lead time, both ways | Supplier 13: 4.4 vs at least 5.9 days; supplier 3: 4.8 vs 6.4 |
| 5 | The orders that never arrived | 16 orders, 2 to 9 days overdue |
| 6 | Whole DC, November | 96.2% vs 93.4% |

[`supplier_lead_time_measures.dax`](supplier_lead_time_measures.dax) has the usual `On Time % (usual)` and `Avg Lead Time (usual)`, the fix `Orders Due`, `On Time by Due`, `Not Arrived`, `On Time % (by due)`, `Avg Lead Time So Far (by due)`, and three check queries.

[`supplier_lead_time.pbix`](supplier_lead_time.pbix) is the Power BI file (PurchaseOrders, Suppliers, Products, DimDate; source `localhost\SQLEXPRESS`; 2 pages). [`supplier_lead_time_pages.pdf`](supplier_lead_time_pages.pdf) is the two pages as a PDF.

How the fix works, in one breath: count every order in the week it was due, not the week it turned up, and treat an order still missing after its due date as late.

## Result

| Supplier 13 | Usual report | By due date |
|---|---|---|
| On time, w/c 16 Nov | 100% (5 of 5) | **50% (5 of 10)** |
| On time, 1 to 28 Nov | 92.3% | **63.2%** (12 not arrived) |
| Average lead time, Nov | 4.4 days | **5.9+ days** |

At DC level the gap is only 2.8 points (96.2% vs 93.4%), because 18 suppliers delivered everything. The problem is visible only supplier by supplier.

## How to spot this in other sectors

Any "how many were on time" report that starts from the completion date: repairs completed this month, complaints answered this week, invoices paid. The ones that never finish drop out. Count from the date they were due instead, and treat still-open as late.

## Limitations

- Synthetic data. The supplier failure is built in on purpose.
- On time is judged by day, with no tolerance and no delivery slot times. Many retailers measure on time to a booked slot, and in full against the quantity ordered; this part does not measure "in full".
- Promised lead time is one number per supplier. Real lead times can differ by product, day of week and season.
- The open orders' lead time is a minimum, measured to 29 Nov.
