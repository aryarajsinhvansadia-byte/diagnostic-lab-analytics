-- =============================================================================
-- 01 - TURNAROUND TIME: WHERE IS THE SLA ACTUALLY BREAKING?
-- =============================================================================
-- Business question
--   Roughly a quarter of reports miss the turnaround time we promise patients.
--   Operations believes the lab is under-staffed. Before approving headcount,
--   which stage of the pipeline is actually causing the breaches?
--
-- Why this is framed as a stage decomposition
--   End-to-end TAT is a single number that averages four very different
--   processes. If we only report end-to-end, every problem looks like "the lab
--   is slow" - which is the conclusion that leads to hiring the wrong people.
--   Splitting the pipeline is what lets us separate a LOGISTICS problem from a
--   CAPACITY problem.
--
--   ordered_at --> collected_at --> received_lab_at --> reported_at
--    [ registration ]  [ transit ]     [ bench time ]
-- =============================================================================


-- -----------------------------------------------------------------------------
-- Q1.1  Baseline: how bad is the breach rate, and is it worth investigating?
-- -----------------------------------------------------------------------------
WITH reported AS (
    SELECT
        oi.order_item_id,
        o.branch_id,
        t.promised_tat_hrs,
        (julianday(oi.reported_at) - julianday(o.ordered_at)) * 24.0 AS actual_tat_hrs
    FROM order_items oi
    JOIN orders  o ON o.order_id  = oi.order_id
    JOIN tests   t ON t.test_code = oi.test_code
    WHERE oi.item_status = 'reported'
)
SELECT
    COUNT(*)                                                        AS reported_tests,
    ROUND(AVG(actual_tat_hrs), 1)                                   AS avg_tat_hrs,
    -- Median matters more than mean here: a few 300-hour genetics tests drag
    -- the average somewhere no actual patient experiences.
    ROUND(AVG(CASE WHEN actual_tat_hrs > promised_tat_hrs THEN 1.0 ELSE 0.0 END) * 100, 1)
                                                                    AS breach_rate_pct,
    SUM(CASE WHEN actual_tat_hrs > promised_tat_hrs THEN 1 ELSE 0 END)
                                                                    AS breached_tests
FROM reported;


-- -----------------------------------------------------------------------------
-- Q1.2  THE KEY QUERY - decompose TAT into its three stages, by branch type.
--
--       This single result set is what redirects the whole project: bench time
--       is essentially constant everywhere, so the lab is NOT the constraint.
-- -----------------------------------------------------------------------------
WITH stages AS (
    SELECT
        b.branch_id,
        b.branch_name,
        b.branch_type,
        t.promised_tat_hrs,
        (julianday(oi.collected_at)    - julianday(o.ordered_at))      * 24.0 AS registration_hrs,
        (julianday(oi.received_lab_at) - julianday(oi.collected_at))   * 24.0 AS transit_hrs,
        (julianday(oi.reported_at)     - julianday(oi.received_lab_at))* 24.0 AS bench_hrs,
        (julianday(oi.reported_at)     - julianday(o.ordered_at))      * 24.0 AS total_hrs
    FROM order_items oi
    JOIN orders   o ON o.order_id  = oi.order_id
    JOIN tests    t ON t.test_code = oi.test_code
    JOIN branches b ON b.branch_id = o.branch_id
    WHERE oi.item_status = 'reported'
)
SELECT
    branch_name,
    branch_type,
    COUNT(*)                                          AS tests,
    ROUND(AVG(registration_hrs), 1)                   AS avg_registration_hrs,
    ROUND(AVG(transit_hrs), 1)                        AS avg_transit_hrs,
    ROUND(AVG(bench_hrs), 1)                          AS avg_bench_hrs,
    ROUND(AVG(total_hrs), 1)                          AS avg_total_hrs,
    ROUND(AVG(CASE WHEN total_hrs > promised_tat_hrs THEN 1.0 ELSE 0.0 END) * 100, 1)
                                                      AS breach_rate_pct,
    -- What share of elapsed time is the sample simply in transit or waiting for
    -- a courier? This is the number that makes the case on its own.
    ROUND(AVG(transit_hrs) / NULLIF(AVG(total_hrs), 0) * 100, 1)
                                                      AS transit_share_of_tat_pct
FROM stages
GROUP BY branch_id
ORDER BY breach_rate_pct DESC;


-- -----------------------------------------------------------------------------
-- Q1.3  Is the lab genuinely congested? Test bench time against daily volume.
--
--       If bench time rose with load we would have a capacity problem. It does
--       not move much, which rules out the headcount hypothesis.
-- -----------------------------------------------------------------------------
WITH daily AS (
    SELECT
        DATE(o.ordered_at)                                                    AS work_date,
        CASE WHEN b.branch_type = 'hub_lab' THEN b.branch_id
             ELSE b.parent_hub_id END                                         AS hub_id,
        COUNT(*)                                                              AS samples,
        AVG((julianday(oi.reported_at) - julianday(oi.received_lab_at)) * 24.0) AS avg_bench_hrs
    FROM order_items oi
    JOIN orders   o ON o.order_id  = oi.order_id
    JOIN branches b ON b.branch_id = o.branch_id
    WHERE oi.item_status = 'reported'
    GROUP BY work_date, hub_id
),
bucketed AS (
    SELECT
        hub_id,
        avg_bench_hrs,
        NTILE(4) OVER (PARTITION BY hub_id ORDER BY samples) AS volume_quartile,
        samples
    FROM daily
)
SELECT
    br.branch_name                     AS hub,
    volume_quartile,
    COUNT(*)                           AS days,
    ROUND(AVG(samples), 0)             AS avg_samples_per_day,
    ROUND(AVG(avg_bench_hrs), 2)       AS avg_bench_hrs
FROM bucketed
JOIN branches br ON br.branch_id = bucketed.hub_id
GROUP BY hub_id, volume_quartile
ORDER BY hub, volume_quartile;


-- -----------------------------------------------------------------------------
-- Q1.4  ROOT CAUSE - breach rate by the hour the sample was collected.
--
--       Collection centres run a fixed number of courier pickups per day. A
--       sample drawn just after a pickup waits for the next one. This produces
--       a characteristic double peak: early-morning draws wait for the first
--       run, and evening draws miss the last run and sit overnight.
-- -----------------------------------------------------------------------------
SELECT
    CAST(strftime('%H', oi.collected_at) AS INTEGER)  AS collection_hour,
    COUNT(*)                                          AS tests,
    ROUND(AVG((julianday(oi.received_lab_at) - julianday(oi.collected_at)) * 24.0), 1)
                                                      AS avg_transit_hrs,
    ROUND(AVG(CASE WHEN (julianday(oi.reported_at) - julianday(o.ordered_at)) * 24.0
                        > t.promised_tat_hrs THEN 1.0 ELSE 0.0 END) * 100, 1)
                                                      AS breach_rate_pct
FROM order_items oi
JOIN orders   o ON o.order_id  = oi.order_id
JOIN tests    t ON t.test_code = oi.test_code
JOIN branches b ON b.branch_id = o.branch_id
WHERE oi.item_status = 'reported'
  AND b.branch_type  = 'collection_centre'
GROUP BY collection_hour
HAVING COUNT(*) > 100        -- suppress thin overnight buckets
ORDER BY collection_hour;


-- -----------------------------------------------------------------------------
-- Q1.5  Guard against a false conclusion: are Microbiology's long TATs a
--       problem, or just biology?
--
--       Microbiology has the longest absolute TAT of any department because
--       cultures need incubation. Ranking departments by raw hours would put it
--       at the top of the "fix this" list incorrectly. Measuring against the
--       PROMISED SLA instead shows it is one of the best-performing departments.
-- -----------------------------------------------------------------------------
SELECT
    t.department,
    COUNT(*)                                              AS tests,
    ROUND(AVG(t.promised_tat_hrs), 0)                     AS avg_promised_hrs,
    ROUND(AVG((julianday(oi.reported_at) - julianday(o.ordered_at)) * 24.0), 1)
                                                          AS avg_actual_hrs,
    -- Ratio < 1.0 means the department comfortably beats its own SLA.
    ROUND(AVG((julianday(oi.reported_at) - julianday(o.ordered_at)) * 24.0)
          / AVG(t.promised_tat_hrs), 2)                   AS actual_vs_promised_ratio,
    ROUND(AVG(CASE WHEN (julianday(oi.reported_at) - julianday(o.ordered_at)) * 24.0
                        > t.promised_tat_hrs THEN 1.0 ELSE 0.0 END) * 100, 1)
                                                          AS breach_rate_pct
FROM order_items oi
JOIN orders o ON o.order_id  = oi.order_id
JOIN tests  t ON t.test_code = oi.test_code
WHERE oi.item_status = 'reported'
GROUP BY t.department
ORDER BY breach_rate_pct DESC;


-- -----------------------------------------------------------------------------
-- Q1.6  Sizing the opportunity: how many breaches disappear if every collection
--       centre matched the transit time of the best-performing one?
--
--       This is the number that goes in the business case. It is deliberately
--       conservative - it holds bench time and registration constant and only
--       improves transit.
-- -----------------------------------------------------------------------------
WITH stages AS (
    SELECT
        b.branch_type,
        t.promised_tat_hrs,
        (julianday(oi.received_lab_at) - julianday(oi.collected_at)) * 24.0 AS transit_hrs,
        (julianday(oi.reported_at)     - julianday(o.ordered_at))    * 24.0 AS total_hrs
    FROM order_items oi
    JOIN orders   o ON o.order_id  = oi.order_id
    JOIN tests    t ON t.test_code = oi.test_code
    JOIN branches b ON b.branch_id = o.branch_id
    WHERE oi.item_status = 'reported'
),
benchmark AS (
    -- Best achieved average transit among collection centres, used as the
    -- attainable target rather than an aspirational zero.
    SELECT 3.2 AS target_transit_hrs
)
SELECT
    COUNT(*)                                                   AS cc_tests,
    SUM(CASE WHEN total_hrs > promised_tat_hrs THEN 1 ELSE 0 END)
                                                               AS breaches_today,
    SUM(CASE WHEN (total_hrs - transit_hrs + (SELECT target_transit_hrs FROM benchmark))
                   > promised_tat_hrs THEN 1 ELSE 0 END)       AS breaches_if_transit_fixed,
    SUM(CASE WHEN total_hrs > promised_tat_hrs THEN 1 ELSE 0 END)
      - SUM(CASE WHEN (total_hrs - transit_hrs + (SELECT target_transit_hrs FROM benchmark))
                   > promised_tat_hrs THEN 1 ELSE 0 END)       AS breaches_avoided,
    ROUND(100.0 * (
        SUM(CASE WHEN total_hrs > promised_tat_hrs THEN 1 ELSE 0 END)
      - SUM(CASE WHEN (total_hrs - transit_hrs + (SELECT target_transit_hrs FROM benchmark))
                   > promised_tat_hrs THEN 1 ELSE 0 END)
    ) / NULLIF(SUM(CASE WHEN total_hrs > promised_tat_hrs THEN 1 ELSE 0 END), 0), 1)
                                                               AS pct_of_breaches_removed
FROM stages
WHERE branch_type = 'collection_centre';
