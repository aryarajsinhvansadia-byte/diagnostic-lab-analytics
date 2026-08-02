-- =============================================================================
-- 05 - MONTHLY KPI VIEW (the recurring operating report)
-- =============================================================================
-- The analyses in 01-04 are one-off investigations. This file is the thing that
-- should run every month afterwards, so the fixes can be tracked rather than
-- assumed. It is written as a set of views so a BI tool can point straight at
-- them without re-implementing the definitions.
--
-- Every metric here is defined once, in SQL, matching docs/kpi-definitions.md.
-- Keeping one definition rather than letting each dashboard invent its own is
-- the difference between a KPI and an argument.
-- =============================================================================

DROP VIEW IF EXISTS v_monthly_kpis;
DROP VIEW IF EXISTS v_branch_scorecard;
DROP VIEW IF EXISTS v_tat_stage_monthly;


-- -----------------------------------------------------------------------------
-- Headline monthly operating metrics.
-- -----------------------------------------------------------------------------
CREATE VIEW v_monthly_kpis AS
WITH item_facts AS (
    SELECT
        strftime('%Y-%m', o.ordered_at)                                  AS month,
        oi.item_status,
        t.promised_tat_hrs,
        (julianday(oi.reported_at) - julianday(o.ordered_at)) * 24.0     AS total_tat_hrs,
        oi.list_price,
        oi.variable_cost
    FROM order_items oi
    JOIN orders o ON o.order_id  = oi.order_id
    JOIN tests  t ON t.test_code = oi.test_code
),
order_facts AS (
    SELECT
        strftime('%Y-%m', o.ordered_at)                                  AS month,
        o.order_id,
        o.net_amount,
        o.discount_amount,
        o.gross_amount,
        COALESCE((SELECT SUM(p.amount) FROM payments p WHERE p.order_id = o.order_id), 0)
                                                                         AS amount_paid
    FROM orders o
    WHERE o.order_status <> 'cancelled'
)
SELECT
    m.month,
    (SELECT COUNT(*)  FROM order_facts f WHERE f.month = m.month)        AS orders,
    (SELECT COUNT(*)  FROM item_facts  i WHERE i.month = m.month)        AS tests,

    -- SLA adherence: share of reported tests delivered within promised TAT.
    (SELECT ROUND(100.0 * AVG(CASE WHEN i.total_tat_hrs <= i.promised_tat_hrs
                                   THEN 1.0 ELSE 0.0 END), 1)
     FROM item_facts i WHERE i.month = m.month AND i.item_status = 'reported')
                                                                         AS sla_adherence_pct,

    -- Sample quality: share of collected samples rejected.
    (SELECT ROUND(100.0 * AVG(CASE WHEN i.item_status = 'sample_rejected'
                                   THEN 1.0 ELSE 0.0 END), 2)
     FROM item_facts i WHERE i.month = m.month)                          AS rejection_pct,

    -- Commercial metrics.
    (SELECT ROUND(SUM(f.net_amount), 0)  FROM order_facts f WHERE f.month = m.month)
                                                                         AS billed_inr,
    (SELECT ROUND(SUM(f.amount_paid), 0) FROM order_facts f WHERE f.month = m.month)
                                                                         AS collected_inr,
    (SELECT ROUND(100.0 * (SUM(f.net_amount) - SUM(f.amount_paid))
                  / NULLIF(SUM(f.net_amount), 0), 1)
     FROM order_facts f WHERE f.month = m.month)                         AS leakage_pct,
    (SELECT ROUND(100.0 * SUM(f.discount_amount) / NULLIF(SUM(f.gross_amount), 0), 1)
     FROM order_facts f WHERE f.month = m.month)                         AS discount_rate_pct,
    (SELECT ROUND(AVG(f.net_amount), 0) FROM order_facts f WHERE f.month = m.month)
                                                                         AS avg_order_value_inr,
    (SELECT ROUND(SUM(i.list_price - i.variable_cost), 0)
     FROM item_facts i WHERE i.month = m.month AND i.item_status = 'reported')
                                                                         AS contribution_inr
FROM (SELECT DISTINCT strftime('%Y-%m', ordered_at) AS month FROM orders) m
ORDER BY m.month;


-- -----------------------------------------------------------------------------
-- Branch scorecard - the operational review pack, one row per branch.
-- -----------------------------------------------------------------------------
CREATE VIEW v_branch_scorecard AS
SELECT
    b.branch_id,
    b.branch_name,
    b.branch_type,
    COUNT(DISTINCT o.order_id)                                            AS orders,
    COUNT(oi.order_item_id)                                               AS tests,

    ROUND(100.0 * AVG(CASE WHEN oi.item_status = 'reported'
                            AND (julianday(oi.reported_at) - julianday(o.ordered_at)) * 24.0
                                <= t.promised_tat_hrs
                           THEN 1.0
                           WHEN oi.item_status = 'reported' THEN 0.0 END), 1)
                                                                          AS sla_adherence_pct,
    ROUND(AVG(CASE WHEN oi.item_status = 'reported'
                   THEN (julianday(oi.received_lab_at) - julianday(oi.collected_at)) * 24.0 END), 1)
                                                                          AS avg_transit_hrs,
    ROUND(AVG(CASE WHEN oi.item_status = 'reported'
                   THEN (julianday(oi.reported_at) - julianday(oi.received_lab_at)) * 24.0 END), 1)
                                                                          AS avg_bench_hrs,
    ROUND(100.0 * AVG(CASE WHEN oi.item_status = 'sample_rejected' THEN 1.0 ELSE 0.0 END), 2)
                                                                          AS rejection_pct,
    -- Billed value must come from a subquery, not SUM() over this join. The join
    -- to order_items fans each order out to one row per test, so summing
    -- o.net_amount here would multiply revenue by the tests-per-order count.
    -- (SUM(DISTINCT ...) is not the fix either - it silently drops genuinely
    --  repeated order values.)
    ROUND((SELECT SUM(o2.net_amount)
             FROM orders o2
            WHERE o2.branch_id = b.branch_id
              AND o2.order_status <> 'cancelled'), 0)                     AS billed_inr
FROM branches b
LEFT JOIN orders      o  ON o.branch_id = b.branch_id AND o.order_status <> 'cancelled'
LEFT JOIN order_items oi ON oi.order_id = o.order_id
LEFT JOIN tests       t  ON t.test_code = oi.test_code
GROUP BY b.branch_id;


-- -----------------------------------------------------------------------------
-- TAT stage trend - proves whether the logistics fix is working over time.
-- -----------------------------------------------------------------------------
CREATE VIEW v_tat_stage_monthly AS
SELECT
    strftime('%Y-%m', o.ordered_at)                                       AS month,
    b.branch_type,
    COUNT(*)                                                              AS tests,
    ROUND(AVG((julianday(oi.collected_at)    - julianday(o.ordered_at))     * 24.0), 2) AS registration_hrs,
    ROUND(AVG((julianday(oi.received_lab_at) - julianday(oi.collected_at))  * 24.0), 2) AS transit_hrs,
    ROUND(AVG((julianday(oi.reported_at)     - julianday(oi.received_lab_at))* 24.0), 2) AS bench_hrs
FROM order_items oi
JOIN orders   o ON o.order_id  = oi.order_id
JOIN branches b ON b.branch_id = o.branch_id
WHERE oi.item_status = 'reported'
GROUP BY month, b.branch_type
ORDER BY month, b.branch_type;


-- -----------------------------------------------------------------------------
-- Sample outputs
-- -----------------------------------------------------------------------------
SELECT * FROM v_monthly_kpis;
SELECT * FROM v_branch_scorecard ORDER BY sla_adherence_pct;
