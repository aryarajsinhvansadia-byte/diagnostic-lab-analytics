-- =============================================================================
-- 02 - REVENUE LEAKAGE: WHERE DOES BILLED REVENUE FAIL TO BECOME CASH?
-- =============================================================================
-- Business question
--   Finance reports that collections trail billings by roughly 9%. Is that a
--   single problem or several different ones, and which is worth fixing first?
--
-- Method note
--   The headline 9% is almost identical at every branch, which initially looks
--   like a uniform, structural cost of doing business. It is not. Segmenting by
--   payer type splits it into three unrelated problems with three different
--   owners. This is the analytical point of the section: an aggregate that
--   looks flat can still be hiding concentrated, fixable losses.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- Q2.1  The misleading view - leakage by branch looks uniform (~9% everywhere).
-- -----------------------------------------------------------------------------
WITH collected AS (
    SELECT order_id, SUM(amount) AS amount_paid
    FROM payments
    GROUP BY order_id
)
SELECT
    b.branch_name,
    COUNT(*)                                                          AS orders,
    ROUND(SUM(o.net_amount), 0)                                       AS billed,
    ROUND(SUM(COALESCE(c.amount_paid, 0)), 0)                         AS collected,
    ROUND(SUM(o.net_amount) - SUM(COALESCE(c.amount_paid, 0)), 0)     AS gap,
    ROUND(100.0 * (SUM(o.net_amount) - SUM(COALESCE(c.amount_paid, 0)))
          / NULLIF(SUM(o.net_amount), 0), 1)                          AS gap_pct
FROM orders o
JOIN branches b ON b.branch_id = o.branch_id
LEFT JOIN collected c ON c.order_id = o.order_id
WHERE o.order_status <> 'cancelled'
GROUP BY b.branch_id
ORDER BY gap DESC;


-- -----------------------------------------------------------------------------
-- Q2.2  THE KEY QUERY - the same leakage split by who is paying.
--
--       Three distinct problems appear:
--         insurance  ~22% gap - claim denials and short settlements
--         corporate  ~16% gap - long credit cycles and negotiated write-downs
--         self_pay    ~3% gap - counter-level under-collection
-- -----------------------------------------------------------------------------
WITH collected AS (
    SELECT order_id, SUM(amount) AS amount_paid
    FROM payments
    GROUP BY order_id
)
SELECT
    p.payer_type,
    COUNT(*)                                                          AS orders,
    ROUND(SUM(o.net_amount), 0)                                       AS billed,
    ROUND(SUM(COALESCE(c.amount_paid, 0)), 0)                         AS collected,
    ROUND(SUM(o.net_amount) - SUM(COALESCE(c.amount_paid, 0)), 0)     AS gap,
    ROUND(100.0 * (SUM(o.net_amount) - SUM(COALESCE(c.amount_paid, 0)))
          / NULLIF(SUM(o.net_amount), 0), 1)                          AS gap_pct,
    -- Orders with no payment record at all: denied claims or never-invoiced work.
    SUM(CASE WHEN c.amount_paid IS NULL THEN 1 ELSE 0 END)            AS orders_never_paid,
    ROUND(SUM(CASE WHEN c.amount_paid IS NULL THEN o.net_amount ELSE 0 END), 0)
                                                                      AS value_never_paid
FROM orders o
JOIN patients p ON p.patient_id = o.patient_id
LEFT JOIN collected c ON c.order_id = o.order_id
WHERE o.order_status <> 'cancelled'
GROUP BY p.payer_type
ORDER BY gap DESC;


-- -----------------------------------------------------------------------------
-- Q2.3  Cash under-collection at the counter, isolated to self-pay cash orders.
--
--       Card and UPI reconcile automatically against the gateway, so a mismatch
--       between billed and paid is only really possible on cash. Two centres sit
--       at 3x the network baseline - that is a supervision/process gap, not a
--       pricing one.
-- -----------------------------------------------------------------------------
WITH cash_orders AS (
    SELECT
        o.order_id,
        o.branch_id,
        o.net_amount,
        SUM(pay.amount) AS amount_paid
    FROM orders o
    JOIN payments pay ON pay.order_id = o.order_id
    WHERE pay.payment_mode = 'cash'
      AND o.order_status <> 'cancelled'
    GROUP BY o.order_id
)
SELECT
    b.branch_name,
    b.branch_type,
    COUNT(*)                                                              AS cash_orders,
    SUM(CASE WHEN amount_paid < net_amount - 1 THEN 1 ELSE 0 END)         AS short_paid_orders,
    ROUND(100.0 * SUM(CASE WHEN amount_paid < net_amount - 1 THEN 1 ELSE 0 END)
          / COUNT(*), 1)                                                  AS short_paid_pct,
    ROUND(SUM(net_amount - amount_paid), 0)                               AS cash_gap,
    -- Average size of a shortfall, to distinguish "rounding down the change"
    -- from material under-collection.
    ROUND(AVG(CASE WHEN amount_paid < net_amount - 1
                   THEN net_amount - amount_paid END), 0)                 AS avg_shortfall
FROM cash_orders co
JOIN branches b ON b.branch_id = co.branch_id
GROUP BY b.branch_id
ORDER BY short_paid_pct DESC;


-- -----------------------------------------------------------------------------
-- Q2.4  Discount authorisation - is "management approval" being used as a
--       catch-all to bypass the rate card?
--
--       Every other discount reason clusters near 11-12%, which is consistent
--       with a published concession policy. management_approval averages double
--       that, and it is the single largest discount category by value despite
--       having the fewest orders.
-- -----------------------------------------------------------------------------
SELECT
    o.discount_reason,
    COUNT(*)                                                      AS orders,
    ROUND(AVG(100.0 * o.discount_amount / NULLIF(o.gross_amount, 0)), 1)
                                                                  AS avg_discount_pct,
    ROUND(MAX(100.0 * o.discount_amount / NULLIF(o.gross_amount, 0)), 1)
                                                                  AS max_discount_pct,
    ROUND(SUM(o.discount_amount), 0)                              AS total_discount_given,
    -- Share of all discount value carried by this reason code.
    ROUND(100.0 * SUM(o.discount_amount)
          / (SELECT SUM(discount_amount) FROM orders WHERE discount_amount > 0), 1)
                                                                  AS pct_of_all_discounts
FROM orders o
WHERE o.discount_amount > 0
GROUP BY o.discount_reason
ORDER BY total_discount_given DESC;


-- -----------------------------------------------------------------------------
-- Q2.5  Where is the loosely-justified discounting concentrated?
--
--       Uses a window function to rank branches by their exposure to high-value
--       management_approval discounts. A control that is being applied evenly
--       would show no concentration; this one is heavily skewed.
-- -----------------------------------------------------------------------------
WITH branch_disc AS (
    SELECT
        b.branch_name,
        COUNT(*)                                                           AS discounted_orders,
        SUM(CASE WHEN o.discount_reason = 'management_approval' THEN 1 ELSE 0 END)
                                                                           AS mgmt_approvals,
        SUM(CASE WHEN o.discount_reason = 'management_approval'
                 THEN o.discount_amount ELSE 0 END)                        AS mgmt_value
    FROM orders o
    JOIN branches b ON b.branch_id = o.branch_id
    WHERE o.discount_amount > 0
    GROUP BY b.branch_id
)
SELECT
    branch_name,
    discounted_orders,
    mgmt_approvals,
    ROUND(100.0 * mgmt_approvals / NULLIF(discounted_orders, 0), 1) AS mgmt_share_pct,
    ROUND(mgmt_value, 0)                                            AS mgmt_discount_value,
    RANK() OVER (ORDER BY 1.0 * mgmt_approvals / NULLIF(discounted_orders, 0) DESC)
                                                                    AS risk_rank
FROM branch_disc
ORDER BY risk_rank;


-- -----------------------------------------------------------------------------
-- Q2.6  Ageing of receivables - how long is third-party money outstanding?
--
--       Feeds the working-capital argument: even the money that IS eventually
--       collected from insurers and corporates is tied up for months.
-- -----------------------------------------------------------------------------
SELECT
    p.payer_type,
    COUNT(*)                                                          AS settled_orders,
    ROUND(AVG(julianday(pay.paid_at) - julianday(o.ordered_at)), 0)   AS avg_days_to_settle,
    MIN(CAST(julianday(pay.paid_at) - julianday(o.ordered_at) AS INT)) AS fastest_days,
    MAX(CAST(julianday(pay.paid_at) - julianday(o.ordered_at) AS INT)) AS slowest_days,
    ROUND(SUM(pay.amount), 0)                                         AS value_settled
FROM orders o
JOIN patients p ON p.patient_id = o.patient_id
JOIN payments pay ON pay.order_id = o.order_id
WHERE o.order_status <> 'cancelled'
GROUP BY p.payer_type
ORDER BY avg_days_to_settle DESC;
