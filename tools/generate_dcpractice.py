"""
Generate DCPractice: a SYNTHETIC regional distribution centre (DC) for a
fictional discount retailer. Every row is made up for practice. None of it
describes a real retailer, supplier, product or warehouse.

Writes sql/01_setup_dcpractice.sql (plain T-SQL, runs on SQL Server 2019+).
The generator is seeded, so running it again gives exactly the same file.

    python tools/generate_dcpractice.py
"""
import math
import random
from datetime import date, timedelta
from pathlib import Path

SEED = 20261216
rng = random.Random(SEED)

START = date(2026, 9, 7)          # Monday, first trading day
WEEKS = 12
END = START + timedelta(days=7 * WEEKS - 1)   # Sunday 29 Nov 2026
DIM_START, DIM_END = date(2026, 8, 1), date(2027, 1, 31)

# Store orders by day of week (Mon..Sun). Stores order more ahead of the weekend.
DOW = [1.00, 0.90, 0.95, 1.10, 1.25, 1.15, 0.65]
# The volume plan uses a flatter profile than stores really order.
PLAN_DOW = [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 0.75]

CATEGORIES = [
    # name, lines, median cases/day, lead time range (days)
    ("Ambient", 60, 34, (3, 7)),
    ("Chilled", 30, 55, (1, 2)),
    ("Frozen", 20, 22, (2, 5)),
    ("Household", 25, 12, (5, 10)),
    ("Seasonal", 15, 9, (14, 21)),
]
CASE_COST = {"Ambient": (8, 22), "Chilled": (10, 26), "Frozen": (12, 30),
             "Household": (9, 28), "Seasonal": (14, 40)}


def poisson(lam):
    if lam <= 0:
        return 0
    if lam > 60:
        return max(0, int(round(rng.gauss(lam, math.sqrt(lam)))))
    L, k, p = math.exp(-lam), 0, 1.0
    while True:
        p *= rng.random()
        if p <= L:
            return k
        k += 1


# ---------------- Suppliers ----------------
suppliers = []
sid = 0
supplier_of_cat = {}
for cat, _, _, (lo, hi) in CATEGORIES:
    n = {"Ambient": 7, "Chilled": 4, "Frozen": 3, "Household": 3, "Seasonal": 3}[cat]
    supplier_of_cat[cat] = []
    for _ in range(n):
        sid += 1
        suppliers.append({"supplier_id": sid, "name": f"Supplier {sid:02d}",
                          "category": cat, "lead_time_days": rng.randint(lo, hi)})
        supplier_of_cat[cat].append(sid)
sup_by_id = {s["supplier_id"]: s for s in suppliers}
# Two suppliers fail late in the period: deliveries due in the last 12 days slip by 10 days.
FAILING = {supplier_of_cat["Ambient"][2], supplier_of_cat["Frozen"][1]}
FAIL_FROM = END - timedelta(days=11)

# ---------------- Products ----------------
products = []
pid = 0
for cat, n, med, _ in CATEGORIES:
    for i in range(n):
        pid += 1
        base = med * math.exp(rng.gauss(0, 0.75))
        lo, hi = CASE_COST[cat]
        products.append({
            "product_id": pid,
            "product_code": f"P{pid:04d}",
            "product_name": f"{cat} line {i + 1:02d}",
            "category": cat,
            "supplier_id": rng.choice(supplier_of_cat[cat]),
            "case_cost": round(rng.uniform(lo, hi), 2),
            "base": base,
        })
# The fastest 20 lines get under-forecast (promotions the forecast misses).
fast = sorted([p for p in products if p["category"] != "Seasonal"], key=lambda p: -p["base"])[:20]
for p in products:
    p["fc_bias"] = 0.0
for p in fast:
    p["fc_bias"] = -0.08
for p in products:
    if p["category"] == "Seasonal":
        p["fc_bias"] = 0.35

days = [START + timedelta(days=i) for i in range((END - START).days + 1)]


def trend(p, d):
    """Seasonal lines grow towards Christmas; everything else is flat."""
    if p["category"] != "Seasonal":
        return 1.0
    t = (d - START).days / (END - START).days
    return 0.6 + 1.9 * t


def expected(p, d):
    return p["base"] * trend(p, d) * DOW[d.weekday()]


# ---------------- Weekly forecasts (made the week before) ----------------
forecasts = []
fc = {}
for p in products:
    for w in range(WEEKS):
        ws = START + timedelta(days=7 * w)
        exp_week = sum(expected(p, ws + timedelta(days=k)) for k in range(7))
        sd = 0.06 + 0.9 / math.sqrt(max(exp_week, 1))
        val = exp_week * (1 + p["fc_bias"] + rng.gauss(0, sd))
        val = max(0, int(round(val)))
        fc[(p["product_id"], ws)] = val
        forecasts.append({"week_start": ws, "product_id": p["product_id"], "forecast_cases": val})

# ---------------- Simulate the DC day by day ----------------
SAFETY_DAYS = {"Ambient": 4, "Chilled": 1, "Frozen": 3, "Household": 5, "Seasonal": 7}
movements, pos = [], []
po_id = 0
for p in products:
    lt = sup_by_id[p["supplier_id"]]["lead_time_days"]
    safety = SAFETY_DAYS[p["category"]]
    stock = int(round(p["base"] * trend(p, START) * (lt + safety + 3)))
    open_pos = []   # dicts with arrive date
    for d in days:
        ws = d - timedelta(days=d.weekday())
        rate = fc[(p["product_id"], ws)] / 7.0
        # receive
        received = 0
        for po in open_pos:
            if po["arrive"] == d:
                received += po["cases_received"]
                po["received_date"] = d
        open_pos = [po for po in open_pos if po["arrive"] != d]
        stock += received
        ordered = poisson(expected(p, d))
        shipped = min(ordered, stock)
        stock -= shipped
        movements.append({"movement_date": d, "product_id": p["product_id"],
                          "cases_received": received, "cases_ordered_by_stores": ordered,
                          "cases_shipped": shipped, "closing_stock": stock})
        # review and reorder
        on_order = sum(po["cases_ordered"] for po in open_pos)
        position = stock + on_order
        if position < rate * (lt + safety):
            qty = int(math.ceil(rate * (lt + safety + 7) - position))
            if qty > 0:
                po_id += 1
                due = d + timedelta(days=lt)
                arrive = due
                got = qty
                if p["supplier_id"] in FAILING and due >= FAIL_FROM:
                    arrive = due + timedelta(days=10)
                elif rng.random() < 0.06:
                    arrive = due + timedelta(days=rng.randint(1, 2))
                if rng.random() < 0.05:
                    got = int(qty * rng.uniform(0.6, 0.95))
                po = {"po_id": po_id, "supplier_id": p["supplier_id"], "product_id": p["product_id"],
                      "order_date": d, "due_date": due, "arrive": arrive, "received_date": None,
                      "cases_ordered": qty, "cases_received": got}
                open_pos.append(po)
                pos.append(po)

# ---------------- Volume plan (daily, whole DC) ----------------
plan = []
for d in days:
    ws = d - timedelta(days=d.weekday())
    week_fc = sum(fc[(p["product_id"], ws)] for p in products)
    share = PLAN_DOW[d.weekday()] / sum(PLAN_DOW)
    plan.append({"plan_date": d, "planned_cases_out": int(round(week_fc * share))})

# ---------------- Write SQL ----------------
def q(v):
    if v is None:
        return "NULL"
    if isinstance(v, date):
        return f"'{v.isoformat()}'"
    if isinstance(v, str):
        return "N'" + v.replace("'", "''") + "'"
    return str(v)


def inserts(table, cols, rows, batch=1000):
    out = []
    for i in range(0, len(rows), batch):
        chunk = rows[i:i + batch]
        out.append(f"INSERT INTO dbo.{table} ({', '.join(cols)}) VALUES")
        out.append(",\n".join("(" + ", ".join(q(r[c]) for c in cols) + ")" for r in chunk) + ";")
        out.append("GO")
    return "\n".join(out)


dim = []
d = DIM_START
while d <= DIM_END:
    dim.append(d)
    d += timedelta(days=1)

counts = {
    "Suppliers": len(suppliers), "Products": len(products), "DailyMovements": len(movements),
    "PurchaseOrders": len(pos), "Forecasts": len(forecasts), "VolumePlan": len(plan), "DimDate": len(dim),
}

header = f"""/*
================================================================================
 01_setup_dcpractice.sql
 Supply chain data traps: setup script
================================================================================

 SYNTHETIC DATA. Every row in this database was generated for practice by
 tools/generate_dcpractice.py (seed {SEED}). It describes one fictional
 regional distribution centre (DC) of a fictional discount retailer. None of
 it describes a real retailer, supplier, product, store or warehouse, and none
 of it comes from any employer.

 What it builds
   Database : DCPractice (created if it does not already exist)
   Tables   : Suppliers ({counts['Suppliers']}), Products ({counts['Products']}),
              DailyMovements ({counts['DailyMovements']:,}: one row per product per day),
              PurchaseOrders ({counts['PurchaseOrders']:,}), Forecasts ({counts['Forecasts']:,}: weekly),
              VolumePlan ({counts['VolumePlan']}: daily), DimDate ({counts['DimDate']} days,
              {DIM_START:%d %b %Y} to {DIM_END:%d %b %Y})
   Trading  : {START:%a %d %b %Y} to {END:%a %d %b %Y} (12 weeks)

 Units: everything is in cases. closing_stock is a LEVEL (a snapshot at the
 end of the day). The other DailyMovements columns are FLOWS (that day only).

 How to run
   1. Open this file in SQL Server Management Studio.
   2. Connect to any SQL Server 2019 or later instance, including Express.
   3. Run the whole file (F5). It takes under a minute.
   4. Check: SELECT COUNT(*) FROM dbo.DailyMovements;  -- expect {counts['DailyMovements']}

 Run it once. If the tables already exist the script stops before changing
 anything. To start again:  USE master; DROP DATABASE DCPractice;
================================================================================
*/

SET NOCOUNT ON;
GO
IF DB_ID(N'DCPractice') IS NULL
    CREATE DATABASE [DCPractice];
GO
USE [DCPractice]
GO
IF OBJECT_ID(N'dbo.DailyMovements', N'U') IS NOT NULL
BEGIN
    RAISERROR(N'DCPractice tables already exist. Nothing was changed. Drop the database first to rebuild it.', 16, 1);
    SET NOEXEC ON;
END
GO

CREATE TABLE dbo.Suppliers (
    supplier_id     int          NOT NULL PRIMARY KEY,
    supplier_name   nvarchar(40) NOT NULL,
    category        nvarchar(20) NOT NULL,
    lead_time_days  int          NOT NULL   -- days from order to due delivery
);
CREATE TABLE dbo.Products (
    product_id      int           NOT NULL PRIMARY KEY,
    product_code    nvarchar(10)  NOT NULL,
    product_name    nvarchar(40)  NOT NULL,
    category        nvarchar(20)  NOT NULL,
    supplier_id     int           NOT NULL,
    case_cost       decimal(9,2)  NOT NULL  -- cost price per case, GBP (synthetic)
);
CREATE TABLE dbo.DailyMovements (
    movement_date            date NOT NULL,
    product_id               int  NOT NULL,
    cases_received           int  NOT NULL,  -- flow: delivered by suppliers that day
    cases_ordered_by_stores  int  NOT NULL,  -- flow: what stores asked for (demand)
    cases_shipped            int  NOT NULL,  -- flow: what the DC sent (capped by stock)
    closing_stock            int  NOT NULL,  -- LEVEL: cases on hand at end of day
    CONSTRAINT PK_DailyMovements PRIMARY KEY (movement_date, product_id)
);
CREATE TABLE dbo.PurchaseOrders (
    po_id           int  NOT NULL PRIMARY KEY,
    supplier_id     int  NOT NULL,
    product_id      int  NOT NULL,
    order_date      date NOT NULL,
    due_date        date NOT NULL,
    received_date   date NULL,               -- NULL = not arrived by {END:%d %b %Y}
    cases_ordered   int  NOT NULL,
    cases_received  int  NULL
);
CREATE TABLE dbo.Forecasts (
    week_start      date NOT NULL,           -- Monday
    product_id      int  NOT NULL,
    forecast_cases  int  NOT NULL,           -- store demand forecast for the week, made the week before
    CONSTRAINT PK_Forecasts PRIMARY KEY (week_start, product_id)
);
CREATE TABLE dbo.VolumePlan (
    plan_date          date NOT NULL PRIMARY KEY,
    planned_cases_out  int  NOT NULL         -- cases the DC planned to ship that day
);
CREATE TABLE dbo.DimDate (
    [date]        date        NOT NULL PRIMARY KEY,
    [year]        int         NOT NULL,
    month_num     int         NOT NULL,
    month_name    nvarchar(10) NOT NULL,
    week_start    date        NOT NULL,      -- Monday of the week
    day_name      nvarchar(10) NOT NULL,
    day_of_week   int         NOT NULL       -- 1 = Monday ... 7 = Sunday
);
GO
"""

for po in pos:
    if po["received_date"] is None:
        po["cases_received"] = None
sup_rows = [{"supplier_id": s["supplier_id"], "supplier_name": s["name"], "category": s["category"],
             "lead_time_days": s["lead_time_days"]} for s in suppliers]
dim_rows = [{"date": x, "year": x.year, "month_num": x.month, "month_name": x.strftime("%B"),
             "week_start": x - timedelta(days=x.weekday()), "day_name": x.strftime("%A"),
             "day_of_week": x.weekday() + 1} for x in dim]

body = [
    inserts("Suppliers", ["supplier_id", "supplier_name", "category", "lead_time_days"], sup_rows),
    inserts("Products", ["product_id", "product_code", "product_name", "category", "supplier_id", "case_cost"], products),
    inserts("DailyMovements", ["movement_date", "product_id", "cases_received", "cases_ordered_by_stores",
                               "cases_shipped", "closing_stock"], movements),
    inserts("PurchaseOrders", ["po_id", "supplier_id", "product_id", "order_date", "due_date", "received_date",
                               "cases_ordered", "cases_received"], pos),
    inserts("Forecasts", ["week_start", "product_id", "forecast_cases"], forecasts),
    inserts("VolumePlan", ["plan_date", "planned_cases_out"], plan),
    inserts("DimDate", ["date", "year", "month_num", "month_name", "week_start", "day_name", "day_of_week"], dim_rows),
]

footer = """
ALTER TABLE dbo.Products       ADD CONSTRAINT FK_Products_Suppliers  FOREIGN KEY (supplier_id) REFERENCES dbo.Suppliers (supplier_id);
ALTER TABLE dbo.DailyMovements ADD CONSTRAINT FK_Movements_Products  FOREIGN KEY (product_id)  REFERENCES dbo.Products (product_id);
ALTER TABLE dbo.DailyMovements ADD CONSTRAINT FK_Movements_Date      FOREIGN KEY (movement_date) REFERENCES dbo.DimDate ([date]);
ALTER TABLE dbo.PurchaseOrders ADD CONSTRAINT FK_PO_Products         FOREIGN KEY (product_id)  REFERENCES dbo.Products (product_id);
ALTER TABLE dbo.PurchaseOrders ADD CONSTRAINT FK_PO_Suppliers        FOREIGN KEY (supplier_id) REFERENCES dbo.Suppliers (supplier_id);
ALTER TABLE dbo.Forecasts      ADD CONSTRAINT FK_Forecasts_Products  FOREIGN KEY (product_id)  REFERENCES dbo.Products (product_id);
ALTER TABLE dbo.VolumePlan     ADD CONSTRAINT FK_VolumePlan_Date     FOREIGN KEY (plan_date)   REFERENCES dbo.DimDate ([date]);
GO
SET NOEXEC OFF;
GO
SELECT 'Suppliers' AS table_name, COUNT(*) AS row_count FROM dbo.Suppliers
UNION ALL SELECT 'Products', COUNT(*) FROM dbo.Products
UNION ALL SELECT 'DailyMovements', COUNT(*) FROM dbo.DailyMovements
UNION ALL SELECT 'PurchaseOrders', COUNT(*) FROM dbo.PurchaseOrders
UNION ALL SELECT 'Forecasts', COUNT(*) FROM dbo.Forecasts
UNION ALL SELECT 'VolumePlan', COUNT(*) FROM dbo.VolumePlan
UNION ALL SELECT 'DimDate', COUNT(*) FROM dbo.DimDate;
GO
"""

out = Path(__file__).resolve().parent.parent / "sql" / "01_setup_dcpractice.sql"
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(header + "\n".join(body) + footer, encoding="utf-8")
print(out, counts)
