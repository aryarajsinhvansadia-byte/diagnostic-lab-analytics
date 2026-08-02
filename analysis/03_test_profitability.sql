-- =============================================================================
-- 03 - TEST MIX PROFITABILITY: WHICH TESTS ACTUALLY MAKE MONEY?
-- =============================================================================
-- Business question
--   The rate card has not been reviewed in two years while reagent and
--   outsourcing costs have moved. Which tests are we effectively selling at or
--   below cost, and how much contribution is at stake?
--
-- Definition that matters for reading these results
--   CONTRIBUTION MARGIN = list_price - variable_cost. It excludes fixed
--   overhead (rent, salaried staff, equipment leases). A test with positive
--   contribution is still worth running even if it looks unprofitable after
--   overhead allocation, because the overhead is incurred regardless. This is
--   the standard trap in test-mix decisions: allocating fixed cost per test and
--   then discontinuing volume, which raises the per-test overhead on whatever
--   is left.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- Q3.1  Full profitability ranking, with volume and total contribution.
--
--       Sorted by margin % (worst first), but total_contribution is the column
--       that should drive action - a 10% margin on high volume can matter more
--       than a 60% margin on 40 tests a year.
-- -----------------------------------------------------------------------------
SELECT
    t.test_code,
    t.test_name,
    t.department,
    CASE WHEN t.is_outsourced = 1 THEN 'outsourced' ELSE 'in-house' END AS fulfilment,
    COUNT(*)                                                            AS volume,
    ROUND(t.list_price, 0)                                              AS list_price,
    ROUND(t.variable_cost, 0)                                           AS variable_cost,
    ROUND(t.list_price - t.variable_cost, 0)                            AS contribution_per_test,
    ROUND(100.0 * (t.list_price - t.variable_cost) / t.list_price, 1)   AS margin_pct,
    ROUND(SUM(oi.list_price - oi.variable_cost), 0)                     AS total_contribution
FROM order_items oi
JOIN tests t ON t.test_code = oi.test_code
WHERE oi.item_status = 'reported'
GROUP BY t.test_code
ORDER BY margin_pct ASC;


-- -----------------------------------------------------------------------------
-- Q3.2  Does outsourcing explain the thin margins?
--
--       Every test in the bottom margin band is outsourced. The lab is acting
--       as a reseller on these, absorbing the referral relationship and the
--       patient-facing SLA while keeping a small spread.
-- -----------------------------------------------------------------------------
SELECT
    CASE WHEN t.is_outsourced = 1 THEN 'outsourced' ELSE 'in-house' END AS fulfilment,
    COUNT(DISTINCT t.test_code)                                         AS distinct_tests,
    COUNT(*)                                                            AS volume,
    ROUND(SUM(oi.list_price), 0)                                        AS gross_revenue,
    ROUND(SUM(oi.variable_cost), 0)                                     AS variable_cost,
    ROUND(SUM(oi.list_price - oi.variable_cost), 0)                     AS contribution,
    ROUND(100.0 * SUM(oi.list_price - oi.variable_cost)
          / NULLIF(SUM(oi.list_price), 0), 1)                           AS blended_margin_pct
FROM order_items oi
JOIN tests t ON t.test_code = oi.test_code
WHERE oi.item_status = 'reported'
GROUP BY t.is_outsourced;


-- -----------------------------------------------------------------------------
-- Q3.3  Discount interaction - the real realised margin.
--
--       Margin computed off the rate card is optimistic, because discounts are
--       applied at ORDER level while cost sits at TEST level. Here the order's
--       discount is allocated across its tests in proportion to list price, so
--       we can see the margin actually realised.
--
--       This is where a thin-margin outsourced test can cross into a loss.
-- -----------------------------------------------------------------------------
WITH order_totals AS (
    SELECT order_id, SUM(list_price) AS order_list_total
    FROM order_items
    GROUP BY order_id
),
realised AS (
    SELECT
        oi.test_code,
        oi.list_price,
        oi.variable_cost,
        -- Proportional share of the order-level discount carried by this test.
        o.discount_amount * (oi.list_price / NULLIF(ot.order_list_total, 0)) AS allocated_discount
    FROM order_items oi
    JOIN orders       o  ON o.order_id  = oi.order_id
    JOIN order_totals ot ON ot.order_id = oi.order_id
    WHERE oi.item_status = 'reported'
      AND o.order_status <> 'cancelled'
)
SELECT
    t.test_name,
    CASE WHEN t.is_outsourced = 1 THEN 'outsourced' ELSE 'in-house' END AS fulfilment,
    COUNT(*)                                                            AS volume,
    ROUND(100.0 * SUM(r.list_price - r.variable_cost)
          / NULLIF(SUM(r.list_price), 0), 1)                            AS rate_card_margin_pct,
    ROUND(100.0 * SUM(r.list_price - r.allocated_discount - r.variable_cost)
          / NULLIF(SUM(r.list_price - r.allocated_discount), 0), 1)     AS realised_margin_pct,
    ROUND(SUM(r.list_price - r.allocated_discount - r.variable_cost), 0)
                                                                        AS realised_contribution,
    -- Tests where discounting has pushed realised contribution negative.
    CASE WHEN SUM(r.list_price - r.allocated_discount - r.variable_cost) < 0
         THEN 'LOSS-MAKING' ELSE '' END                                 AS flag
FROM realised r
JOIN tests t ON t.test_code = r.test_code
GROUP BY r.test_code
ORDER BY realised_margin_pct ASC
LIMIT 12;


-- -----------------------------------------------------------------------------
-- Q3.4  Concentration - how much of total contribution comes from how few tests?
--
--       Running cumulative share (Pareto). Tells us how much of the P&L we can
--       influence by repricing a short list of tests rather than the whole
--       catalogue.
-- -----------------------------------------------------------------------------
WITH per_test AS (
    SELECT
        t.test_name,
        COUNT(*)                                        AS volume,
        SUM(oi.list_price - oi.variable_cost)           AS contribution
    FROM order_items oi
    JOIN tests t ON t.test_code = oi.test_code
    WHERE oi.item_status = 'reported'
    GROUP BY t.test_code
)
SELECT
    test_name,
    volume,
    ROUND(contribution, 0)                                                AS contribution,
    ROUND(100.0 * contribution / SUM(contribution) OVER (), 1)            AS pct_of_total,
    ROUND(100.0 * SUM(contribution) OVER (ORDER BY contribution DESC
                                          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
          / SUM(contribution) OVER (), 1)                                 AS cumulative_pct,
    ROW_NUMBER() OVER (ORDER BY contribution DESC)                        AS rank
FROM per_test
ORDER BY contribution DESC;


-- -----------------------------------------------------------------------------
-- Q3.5  Repricing scenario - what does closing the gap on outsourced tests earn?
--
--       Models lifting outsourced tests to a 55% contribution margin, which is
--       roughly the in-house blended rate. Deliberately holds volume constant;
--       the demand elasticity caveat is stated in the findings write-up rather
--       than hidden in the maths.
-- -----------------------------------------------------------------------------
SELECT
    t.test_name,
    COUNT(*)                                                        AS annual_volume,
    ROUND(t.list_price, 0)                                          AS current_price,
    ROUND(t.variable_cost / 0.45, 0)                                AS price_for_55pct_margin,
    ROUND(t.variable_cost / 0.45 - t.list_price, 0)                 AS price_increase_needed,
    ROUND(COUNT(*) * (t.variable_cost / 0.45 - t.list_price), 0)    AS contribution_uplift
FROM order_items oi
JOIN tests t ON t.test_code = oi.test_code
WHERE oi.item_status = 'reported'
  AND t.is_outsourced = 1
GROUP BY t.test_code
HAVING price_increase_needed > 0
ORDER BY contribution_uplift DESC;
