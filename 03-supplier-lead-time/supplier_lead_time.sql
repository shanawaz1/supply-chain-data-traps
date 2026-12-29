/* =====================================================================
   Supplier lead time. 100% on time, and half the deliveries never came.
   Database: DCPractice (SYNTHETIC data, built for practice; not a real retailer).
   Build it first with sql/01_setup_dcpractice.sql.
   Run each step in order, in ONE query window.
   Every EXPECT below is the result from SQL Server 2022.
   Data as at Sun 29 Nov 2026. An order still open on that day has received_date NULL.
   ===================================================================== */
USE DCPractice;
GO
SET NOCOUNT ON;
DECLARE @asat date = '2026-11-29';

/* ---------- STEP 0. Profile purchase orders ----------
   EXPECT: orders 1623, suppliers 20, first_order 2026-09-07, last_order 2026-11-29,
   received 1513, still_open 110, open_and_overdue 16.
   Three dates on every order: order_date, due_date (order + supplier lead time),
   received_date. "Overdue" = still open and due before 29 Nov. */
SELECT
    COUNT(*)                                                         AS orders,
    COUNT(DISTINCT supplier_id)                                      AS suppliers,
    MIN(order_date)                                                  AS first_order,
    MAX(order_date)                                                  AS last_order,
    SUM(CASE WHEN received_date IS NOT NULL THEN 1 ELSE 0 END)       AS received,
    SUM(CASE WHEN received_date IS NULL THEN 1 ELSE 0 END)           AS still_open,
    SUM(CASE WHEN received_date IS NULL AND due_date < @asat THEN 1 ELSE 0 END) AS open_and_overdue
FROM dbo.PurchaseOrders;

/* ---------- STEP 1. The USUAL report: deliveries received, by week received ----------
   "Of the deliveries we booked in this week, how many were on time?"
   Supplier 13 (frozen, promised lead time 4 days).
   EXPECT: 12 rows. The last three:
     2026-11-09   7 received  7 on time  100.0
     2026-11-16   5 received  5 on time  100.0   <- looks perfect
     2026-11-23   1 received  0 on time    0.0   <- PO 1054, due 18 Nov, received 28 Nov
   An order that never arrives has no received_date, so it is in no week at all. */
SELECT
    d.week_start                                                     AS week_received,
    COUNT(*)                                                         AS received,
    SUM(CASE WHEN po.received_date <= po.due_date THEN 1 ELSE 0 END) AS on_time,
    CAST(100.0 * SUM(CASE WHEN po.received_date <= po.due_date THEN 1 ELSE 0 END) / COUNT(*) AS decimal(5,1)) AS on_time_pct
FROM dbo.PurchaseOrders po
JOIN dbo.DimDate d ON d.[date] = po.received_date
WHERE po.supplier_id = 13
GROUP BY d.week_start
ORDER BY d.week_start;

/* ---------- STEP 2. The fix: judge every order by the week it was DUE ----------
   An order due before 29 Nov is on time only if it arrived on or before its due date.
   Still open = late. Orders due on 29 Nov itself are left out (not late yet).
   EXPECT: 12 rows. The last three:
     2026-11-09   7 due   7 on time  100.0
     2026-11-16  10 due   5 on time  4 not arrived   50.0   <- 1 came 10 days late, 4 never came
     2026-11-23   8 due   0 on time  8 not arrived    0.0   <- none of 8 arrived
   Up to 15 Nov both methods agree. They split once orders stop arriving. */
SELECT
    d.week_start                                                     AS week_due,
    COUNT(*)                                                         AS due,
    SUM(CASE WHEN po.received_date <= po.due_date THEN 1 ELSE 0 END) AS on_time,
    SUM(CASE WHEN po.received_date IS NULL THEN 1 ELSE 0 END)        AS not_arrived,
    CAST(100.0 * SUM(CASE WHEN po.received_date <= po.due_date THEN 1 ELSE 0 END) / COUNT(*) AS decimal(5,1)) AS on_time_pct
FROM dbo.PurchaseOrders po
JOIN dbo.DimDate d ON d.[date] = po.due_date
WHERE po.supplier_id = 13
  AND po.due_date < @asat
GROUP BY d.week_start
ORDER BY d.week_start;

/* ---------- STEP 3. November (1 to 28 Nov), both ways, by supplier group ----------
   EXPECT: 3 rows.
     Supplier 13   received 26, on time 24 = 92.3%   |  due 38, on time 24 = 63.2%, 12 not arrived
     Supplier 3    received 12, on time 11 = 91.7%   |  due 16, on time 11 = 68.8%,  4 not arrived
     Other 18      received 488, on time 471 = 96.5% |  due 488, on time 471 = 96.5%, 0 not arrived
   For the 18 suppliers that delivered everything, the two methods agree.
   For the two that stopped delivering, the usual report hides it. */
DECLARE @from date = '2026-11-01', @to date = '2026-11-28';
SELECT
    CASE WHEN supplier_id IN (3, 13) THEN 'Supplier ' + CAST(supplier_id AS varchar(3)) ELSE 'Other 18' END AS supplier_group,
    COUNT(CASE WHEN received_date BETWEEN @from AND @to THEN 1 END)                              AS received,
    SUM(CASE WHEN received_date BETWEEN @from AND @to AND received_date <= due_date THEN 1 ELSE 0 END) AS on_time_by_received,
    CAST(100.0 * SUM(CASE WHEN received_date BETWEEN @from AND @to AND received_date <= due_date THEN 1 ELSE 0 END)
         / COUNT(CASE WHEN received_date BETWEEN @from AND @to THEN 1 END) AS decimal(5,1))       AS pct_by_received,
    COUNT(CASE WHEN due_date BETWEEN @from AND @to THEN 1 END)                                   AS due,
    SUM(CASE WHEN due_date BETWEEN @from AND @to AND received_date <= due_date THEN 1 ELSE 0 END)  AS on_time_by_due,
    SUM(CASE WHEN due_date BETWEEN @from AND @to AND received_date IS NULL THEN 1 ELSE 0 END)      AS not_arrived,
    CAST(100.0 * SUM(CASE WHEN due_date BETWEEN @from AND @to AND received_date <= due_date THEN 1 ELSE 0 END)
         / COUNT(CASE WHEN due_date BETWEEN @from AND @to THEN 1 END) AS decimal(5,1))            AS pct_by_due
FROM dbo.PurchaseOrders
GROUP BY CASE WHEN supplier_id IN (3, 13) THEN 'Supplier ' + CAST(supplier_id AS varchar(3)) ELSE 'Other 18' END
ORDER BY supplier_group DESC;

/* ---------- STEP 4. The same trap in average lead time ----------
   Usual: average days from order to receipt, over orders RECEIVED in November.
   Fix: orders DUE in November, counting a still-open order's days so far (to 29 Nov).
   That is a minimum: the real lead time can only grow.
   EXPECT: 2 rows.
     Supplier 13  promised 4  usual 4.4 days  fix 5.9 days (at least)
     Supplier 3   promised 4  usual 4.8 days  fix 6.4 days (at least) */
SELECT
    po.supplier_id,
    s.lead_time_days AS promised_days,
    CAST(AVG(CASE WHEN po.received_date BETWEEN @from AND @to
                  THEN 1.0 * DATEDIFF(day, po.order_date, po.received_date) END) AS decimal(5,1)) AS usual_avg_days,
    CAST(AVG(CASE WHEN po.due_date BETWEEN @from AND @to
                  THEN 1.0 * DATEDIFF(day, po.order_date, COALESCE(po.received_date, @asat)) END) AS decimal(5,1)) AS fix_avg_days_at_least
FROM dbo.PurchaseOrders po
JOIN dbo.Suppliers s ON s.supplier_id = po.supplier_id
WHERE po.supplier_id IN (13, 3)
GROUP BY po.supplier_id, s.lead_time_days
ORDER BY po.supplier_id DESC;

/* ---------- STEP 5. The orders that never arrived ----------
   EXPECT: 16 rows (12 from supplier 13, 4 from supplier 3), oldest due 2026-11-20,
   9 days overdue. They sit behind the 14 supplier 3 and 13 lines at risk in part 1
   (01-stock-cover, step 6). P0103 and P0109 have two open orders each. */
SELECT
    po.po_id, po.supplier_id, p.product_code, po.order_date, po.due_date,
    DATEDIFF(day, po.due_date, @asat) AS days_overdue,
    po.cases_ordered
FROM dbo.PurchaseOrders po
JOIN dbo.Products p ON p.product_id = po.product_id
WHERE po.received_date IS NULL
  AND po.due_date < @asat
ORDER BY po.due_date, po.supplier_id, p.product_code;

/* ---------- STEP 6. Whole DC, November, both ways ----------
   EXPECT: received 526, on time 506 = 96.2%  |  due 542, on time 506 = 93.4%.
   At DC level the gap is 2.8 points. At supplier level it is 29. */
SELECT
    COUNT(CASE WHEN received_date BETWEEN @from AND @to THEN 1 END) AS received,
    SUM(CASE WHEN received_date BETWEEN @from AND @to AND received_date <= due_date THEN 1 ELSE 0 END) AS on_time_by_received,
    CAST(100.0 * SUM(CASE WHEN received_date BETWEEN @from AND @to AND received_date <= due_date THEN 1 ELSE 0 END)
         / COUNT(CASE WHEN received_date BETWEEN @from AND @to THEN 1 END) AS decimal(5,1)) AS pct_by_received,
    COUNT(CASE WHEN due_date BETWEEN @from AND @to THEN 1 END)      AS due,
    SUM(CASE WHEN due_date BETWEEN @from AND @to AND received_date <= due_date THEN 1 ELSE 0 END) AS on_time_by_due,
    CAST(100.0 * SUM(CASE WHEN due_date BETWEEN @from AND @to AND received_date <= due_date THEN 1 ELSE 0 END)
         / COUNT(CASE WHEN due_date BETWEEN @from AND @to THEN 1 END) AS decimal(5,1)) AS pct_by_due
FROM dbo.PurchaseOrders;
