-- =============================================================================
-- 04 - REFERRAL DEPENDENCY AND SAMPLE QUALITY
-- =============================================================================
-- Two questions that sit outside the TAT and revenue threads but surfaced
-- during the same review:
--   (a) How exposed is the business if a small number of referrers leave?
--   (b) What do rejected samples actually cost, and where do they come from?
-- =============================================================================


-- -----------------------------------------------------------------------------
-- Q4.1  Referral concentration - revenue dependency on individual doctors.
--
--       Uses a cumulative window to answer "how few doctors make up half our
--       referred revenue?" - the standard way to express key-man risk.
-- -----------------------------------------------------------------------------
WITH doctor_rev AS (
    SELECT
        o.doctor_id,
        COUNT(*)             AS orders,
        SUM(o.net_amount)    AS revenue
    FROM orders o
    WHERE o.doctor_id IS NOT NULL
      AND o.order_status <> 'cancelled'
    GROUP BY o.doctor_id
)
SELECT
    d.doctor_name,
    d.speciality,
    d.referral_type,
    dr.orders,
    ROUND(dr.revenue, 0)                                                   AS revenue,
    ROUND(100.0 * dr.revenue / SUM(dr.revenue) OVER (), 1)                 AS pct_of_referred_revenue,
    ROUND(100.0 * SUM(dr.revenue) OVER (ORDER BY dr.revenue DESC
                                        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
          / SUM(dr.revenue) OVER (), 1)                                    AS cumulative_pct,
    -- Commission actually payable to empanelled referrers.
    ROUND(dr.revenue * d.commission_pct, 0)                                AS commission_cost,
    ROW_NUMBER() OVER (ORDER BY dr.revenue DESC)                           AS rank
FROM doctor_rev dr
JOIN doctors d ON d.doctor_id = dr.doctor_id
ORDER BY dr.revenue DESC
LIMIT 20;


-- -----------------------------------------------------------------------------
-- Q4.2  Is the top referrer's business also our most discounted business?
--
--       Concentration is tolerable if the revenue is high quality. It is a
--       different conversation if the largest referrer is also the one whose
--       orders carry the deepest discounts.
-- -----------------------------------------------------------------------------
WITH ranked AS (
    SELECT
        o.doctor_id,
        SUM(o.net_amount) AS revenue,
        ROW_NUMBER() OVER (ORDER BY SUM(o.net_amount) DESC) AS rk
    FROM orders o
    WHERE o.doctor_id IS NOT NULL AND o.order_status <> 'cancelled'
    GROUP BY o.doctor_id
)
SELECT
    CASE WHEN r.rk <= 3  THEN 'Top 3 referrers'
         WHEN r.rk <= 15 THEN 'Referrers 4-15'
         ELSE 'Long tail (16+)' END                                   AS referrer_band,
    COUNT(DISTINCT o.doctor_id)                                       AS doctors,
    COUNT(*)                                                          AS orders,
    ROUND(SUM(o.net_amount), 0)                                       AS net_revenue,
    ROUND(AVG(100.0 * o.discount_amount / NULLIF(o.gross_amount, 0)), 1)
                                                                      AS avg_discount_pct,
    ROUND(AVG(o.net_amount), 0)                                       AS avg_order_value
FROM orders o
JOIN ranked r ON r.doctor_id = o.doctor_id
WHERE o.order_status <> 'cancelled'
GROUP BY referrer_band
ORDER BY net_revenue DESC;


-- -----------------------------------------------------------------------------
-- Q4.3  Sample rejection rate by branch and collection mode.
--
--       A rejected sample is a triple cost: the reagents are not consumed but
--       the phlebotomy and transport are, the patient must be recalled, and the
--       TAT clock effectively restarts.
-- -----------------------------------------------------------------------------
SELECT
    b.branch_name,
    CASE WHEN o.home_collection = 1 THEN 'home collection' ELSE 'at centre' END
                                                                          AS collection_mode,
    COUNT(*)                                                              AS tests,
    SUM(CASE WHEN oi.item_status = 'sample_rejected' THEN 1 ELSE 0 END)   AS rejected,
    ROUND(100.0 * SUM(CASE WHEN oi.item_status = 'sample_rejected' THEN 1 ELSE 0 END)
          / COUNT(*), 1)                                                  AS rejection_pct
FROM order_items oi
JOIN orders   o ON o.order_id  = oi.order_id
JOIN branches b ON b.branch_id = o.branch_id
GROUP BY b.branch_id, o.home_collection
HAVING COUNT(*) > 250
ORDER BY rejection_pct DESC;


-- -----------------------------------------------------------------------------
-- Q4.4  Why are samples rejected? Reason codes drive different fixes.
--
--       Haemolysis points at draw technique and cold chain; unlabelled samples
--       point at a barcode/process gap; insufficient quantity points at tube
--       selection. These are three different training interventions.
-- -----------------------------------------------------------------------------
SELECT
    oi.rejection_reason,
    COUNT(*)                                                              AS rejections,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)                    AS pct_of_rejections,
    -- Revenue that had to be re-worked or refunded as a result.
    ROUND(SUM(oi.list_price), 0)                                          AS test_value_affected
FROM order_items oi
WHERE oi.item_status = 'sample_rejected'
GROUP BY oi.rejection_reason
ORDER BY rejections DESC;


-- -----------------------------------------------------------------------------
-- Q4.5  Cost of poor sample quality, network-wide.
--
--       Costed at the phlebotomy + transport + admin recall cost of a wasted
--       collection. The per-event figure is an assumption stated explicitly so
--       the reader can substitute their own.
-- -----------------------------------------------------------------------------
WITH assumptions AS (
    SELECT
        120.0 AS recollection_cost_inr,   -- consumables + phlebotomist time
        60.0  AS recall_admin_cost_inr    -- calling the patient, re-registration
)
SELECT
    COUNT(*)                                                        AS rejected_samples,
    ROUND(COUNT(*) * ((SELECT recollection_cost_inr FROM assumptions)
                    + (SELECT recall_admin_cost_inr FROM assumptions)), 0)
                                                                    AS direct_cost_inr,
    ROUND(SUM(oi.list_price), 0)                                    AS revenue_at_risk_inr,
    -- Rejections are concentrated: the share coming from the worst branch tells
    -- us how much of this is addressable with a single targeted intervention.
    ROUND(100.0 * SUM(CASE WHEN o.branch_id = 4 THEN 1 ELSE 0 END) / COUNT(*), 1)
                                                                    AS pct_from_worst_branch
FROM order_items oi
JOIN orders o ON o.order_id = oi.order_id
WHERE oi.item_status = 'sample_rejected';
