/* =====================================================================
   Stock cover. The DC has a week of stock, so why are stores short?
   Database: DCPractice (SYNTHETIC data, built for practice; not a real retailer).
   Build it first with sql/01_setup_dcpractice.sql.
   Run each step in order, in ONE query window (steps 3 to 9 share #cover).
   Every EXPECT below is the result from SQL Server 2022.
   ===================================================================== */
USE DCPractice;
GO
SET NOCOUNT ON;

/* ---------- STEP 0. Profile the movements table ----------
   EXPECT: 1 row.
     movement_rows 12600, products 150, first_day 2026-09-07, last_day 2026-11-29,
     cases_ordered 473646, cases_shipped 471555.
   One row per product per day. Stores order, the DC ships what it has. */
SELECT
    COUNT(*)                     AS movement_rows,
    COUNT(DISTINCT product_id)   AS products,
    MIN(movement_date)           AS first_day,
    MAX(movement_date)           AS last_day,
    SUM(cases_ordered_by_stores) AS cases_ordered,
    SUM(cases_shipped)           AS cases_shipped
FROM dbo.DailyMovements;

/* ---------- STEP 1. Prove closing_stock is a level, not a flow ----------
   EXPECT: rows_checked 12450, rows_that_break 0.
   Yesterday's stock + received - shipped = today's stock on every row.
   So closing_stock is a snapshot. Read it on one day; never add it up over days.
   (Adding the 7 days of the last week gives 253,603 cases. The DC held 39,752.) */
WITH ordered AS (
    SELECT
        closing_stock, cases_received, cases_shipped,
        LAG(closing_stock) OVER (PARTITION BY product_id ORDER BY movement_date) AS prev_stock
    FROM dbo.DailyMovements
)
SELECT
    COUNT(*) AS rows_checked,
    SUM(CASE WHEN prev_stock + cases_received - cases_shipped <> closing_stock THEN 1 ELSE 0 END) AS rows_that_break
FROM ordered
WHERE prev_stock IS NOT NULL;

/* ---------- Build #cover: one row per product at the snapshot date ----------
   stock       closing_stock on Sun 29 Nov 2026
   avg_demand  average cases stores ORDERED per day over the last 28 days
               (2 to 29 Nov). Demand, not shipments: a line that is out of stock
               ships nothing, which would make its demand look like zero.
   cover_days  stock / avg_demand: how many days the stock lasts at that rate
   next_due    due date of the earliest purchase order not yet received
   EXPECT: 150 rows. */
DECLARE @snap date = '2026-11-29';

DROP TABLE IF EXISTS #cover;
SELECT
    p.product_id,
    p.product_code,
    p.category,
    p.supplier_id,
    s.lead_time_days,
    p.case_cost,
    m.closing_stock                                         AS stock,
    d.avg_demand,
    CAST(m.closing_stock / d.avg_demand AS decimal(9,1))    AS cover_days,
    po.next_due
INTO #cover
FROM dbo.Products  p
JOIN dbo.Suppliers s ON s.supplier_id = p.supplier_id
JOIN dbo.DailyMovements m ON m.product_id = p.product_id AND m.movement_date = @snap
CROSS APPLY (
    SELECT SUM(x.cases_ordered_by_stores) / 28.0 AS avg_demand
    FROM dbo.DailyMovements x
    WHERE x.product_id = p.product_id
      AND x.movement_date >  DATEADD(day, -28, @snap)
      AND x.movement_date <= @snap
) d
OUTER APPLY (
    SELECT MIN(o.due_date) AS next_due
    FROM dbo.PurchaseOrders o
    WHERE o.product_id = p.product_id
      AND (o.received_date IS NULL OR o.received_date > @snap)
) po;

SELECT COUNT(*) AS products_in_cover FROM #cover;

/* ---------- STEP 2. The USUAL report: one cover number for the DC ----------
   Total stock / total daily demand.
   EXPECT: stock 39752, daily_demand 5700.6, dc_cover_days 7.0
   "A week of stock. Nothing to worry about." */
SELECT
    SUM(stock)                                          AS stock,
    CAST(SUM(avg_demand) AS decimal(9,1))               AS daily_demand,
    CAST(SUM(stock) / SUM(avg_demand) AS decimal(9,1))  AS dc_cover_days
FROM #cover;

/* ---------- STEP 3. Split by category: still looks manageable ----------
   EXPECT: 5 rows.
     Ambient    60  7.5      Chilled   30  5.2      Frozen  20  2.6
     Household  25 10.1      Seasonal  15 22.0
   Frozen looks low but not empty. Seasonal looks high. Both are averages. */
SELECT
    category,
    COUNT(*)                                            AS lines,
    CAST(SUM(stock) / SUM(avg_demand) AS decimal(9,1))  AS cover_days
FROM #cover
GROUP BY category
ORDER BY category;

/* ---------- STEP 4. Line by line: the spread the average hides ----------
   EXPECT: 6 rows.
     0 (empty)          11
     0.1 to 1.9          3
     2 to 6.9           55
     7 to 13.9          64
     14 to 27.9         13
     28 or more          4
   11 lines have no stock at all. 4 lines have a month or more. */
SELECT
    band,
    COUNT(*) AS lines
FROM (
    SELECT
        CASE WHEN stock = 0          THEN '0 (empty)'
             WHEN cover_days < 2     THEN '0.1 to 1.9'
             WHEN cover_days < 7     THEN '2 to 6.9'
             WHEN cover_days < 14    THEN '7 to 13.9'
             WHEN cover_days < 28    THEN '14 to 27.9'
             ELSE '28 or more' END AS band,
        CASE WHEN stock = 0          THEN 1
             WHEN cover_days < 2     THEN 2
             WHEN cover_days < 7     THEN 3
             WHEN cover_days < 14    THEN 4
             WHEN cover_days < 28    THEN 5
             ELSE 6 END AS band_order
    FROM #cover
) b
GROUP BY band, band_order
ORDER BY band_order;

/* ---------- STEP 5. The fix: compare each line's cover with its next delivery ----------
   A line is at risk when stores will not get it, in this order:
     Empty                     no stock now
     Delivery overdue          stock left, but the next order was due before today
     No order, runs out first  no open order, and cover is shorter than the lead time,
                               so even an order placed today lands too late
     Runs out before delivery  cover is shorter than the days until the next order is due
   EXPECT: 4 rows.
     Empty 11, Delivery overdue 3, No order, runs out first 1, OK 135.
   15 of 150 lines (10%) are at risk. No line falls in "Runs out before delivery". */
DROP TABLE IF EXISTS #status;
SELECT
    c.*,
    DATEDIFF(day, next_due, @snap) AS days_overdue,
    CASE WHEN stock = 0                                     THEN 'Empty'
         WHEN next_due < @snap                              THEN 'Delivery overdue'
         WHEN next_due IS NULL AND cover_days < lead_time_days THEN 'No order, runs out first'
         WHEN cover_days < DATEDIFF(day, @snap, next_due)   THEN 'Runs out before delivery'
         ELSE 'OK' END AS status
INTO #status
FROM #cover c;

SELECT status, COUNT(*) AS lines
FROM #status
GROUP BY status
ORDER BY CASE status WHEN 'Empty' THEN 1 WHEN 'Delivery overdue' THEN 2
                     WHEN 'No order, runs out first' THEN 3 WHEN 'Runs out before delivery' THEN 4 ELSE 5 END;

/* ---------- STEP 6. The at-risk lines ----------
   EXPECT: 15 rows. Top of the list:
     P0100  Frozen   supplier 13  stock 0  demand 90.5/day  due 2026-11-20  9 days overdue
     P0105  Frozen   supplier 13  stock 0  demand 83.9/day  due 2026-11-23  6 days overdue
   These 15 lines take 363.0 cases a day of store demand (step 7). */
SELECT
    product_code, category, supplier_id, stock,
    CAST(avg_demand AS decimal(9,1)) AS demand_per_day,
    cover_days, lead_time_days, next_due, days_overdue, status
FROM #status
WHERE status <> 'OK'
ORDER BY stock, avg_demand DESC;

/* ---------- STEP 7. Who is behind it: at-risk lines by supplier ----------
   EXPECT: 3 rows.
     supplier 13  10 lines  299.9 cases/day   oldest due 2026-11-20
     supplier 3    4 lines   58.9 cases/day   oldest due 2026-11-20
     supplier 6    1 line     4.3 cases/day   (no open order)
   14 of the 15 lines come from 2 suppliers with overdue deliveries.
   Total demand at risk: 363.0 of 5,700.6 cases a day (6.4%). */
SELECT
    supplier_id,
    COUNT(*)                                AS lines_at_risk,
    CAST(SUM(avg_demand) AS decimal(9,1))   AS demand_per_day,
    MIN(next_due)                           AS oldest_due
FROM #status
WHERE status <> 'OK'
GROUP BY supplier_id
ORDER BY SUM(avg_demand) DESC;

SELECT
    CAST(SUM(CASE WHEN status <> 'OK' THEN avg_demand END) AS decimal(9,1)) AS demand_at_risk,
    CAST(SUM(avg_demand) AS decimal(9,1))                                   AS total_demand,
    CAST(100.0 * SUM(CASE WHEN status <> 'OK' THEN avg_demand END) / SUM(avg_demand) AS decimal(5,1)) AS pct_at_risk
FROM #status;

/* ---------- STEP 8. Proof stores are already short ----------
   Last week (23 to 29 Nov), the 15 at-risk lines vs the other 135.
   EXPECT: 2 rows.
     At risk  ordered 2461   shipped 902    fill 36.7%
     OK       ordered 37461  shipped 37432  fill 99.9%
   The DC-wide fill rate that week is 96.0% (38,334 of 39,922), which also hides this. */
SELECT
    CASE WHEN s.status <> 'OK' THEN 'At risk' ELSE 'OK' END AS line_group,
    SUM(m.cases_ordered_by_stores)  AS ordered,
    SUM(m.cases_shipped)            AS shipped,
    CAST(100.0 * SUM(m.cases_shipped) / SUM(m.cases_ordered_by_stores) AS decimal(5,1)) AS fill_pct
FROM dbo.DailyMovements m
JOIN #status s ON s.product_id = m.product_id
WHERE m.movement_date BETWEEN '2026-11-23' AND @snap
GROUP BY CASE WHEN s.status <> 'OK' THEN 'At risk' ELSE 'OK' END;

/* ---------- STEP 9. The other side of the average: too much stock ----------
   EXPECT: 1 row. lines 4, stock 2,050 cases, value 48,286.55 (GBP, synthetic cost price),
   all Seasonal. These lines pull the DC average UP and hide the empty ones. */
SELECT
    COUNT(*)                     AS lines,
    SUM(stock)                   AS stock_cases,
    SUM(stock * case_cost)       AS stock_value,
    MIN(category)                AS category_min,
    MAX(category)                AS category_max
FROM #status
WHERE cover_days >= 28;
