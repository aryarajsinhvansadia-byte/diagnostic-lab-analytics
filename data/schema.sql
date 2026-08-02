-- =============================================================================
-- Diagnostic Lab Operations - Analytical Schema
-- =============================================================================
-- Target engine : SQLite 3.35+ (portable; queries use ANSI-standard SQL and
--                 window functions so they translate to PostgreSQL/MySQL 8+)
--
-- Grain notes (important for anyone reading the analysis queries):
--   orders      : one row per patient visit / requisition
--   order_items : one row per TEST within a visit  <- the analytical grain
--   payments    : one row per payment event (an order may be paid in parts)
--
-- The turnaround-time (TAT) pipeline is modelled as four timestamps on
-- order_items so each STAGE can be measured independently:
--   ordered_at -> collected_at -> received_lab_at -> reported_at
-- Measuring only the end-to-end time hides which stage is actually failing;
-- splitting it is what makes the root-cause analysis possible.
-- =============================================================================

PRAGMA foreign_keys = ON;

DROP TABLE IF EXISTS payments;
DROP TABLE IF EXISTS order_items;
DROP TABLE IF EXISTS orders;
DROP TABLE IF EXISTS tests;
DROP TABLE IF EXISTS doctors;
DROP TABLE IF EXISTS patients;
DROP TABLE IF EXISTS branches;

-- -----------------------------------------------------------------------------
-- Reference data
-- -----------------------------------------------------------------------------

CREATE TABLE branches (
    branch_id        INTEGER PRIMARY KEY,
    branch_name      TEXT    NOT NULL,
    city             TEXT    NOT NULL,
    branch_type      TEXT    NOT NULL CHECK (branch_type IN ('hub_lab', 'collection_centre')),
    -- collection centres have no on-site lab: samples travel to a hub, which is
    -- a structural driver of TAT that the analysis has to account for.
    parent_hub_id    INTEGER REFERENCES branches (branch_id),
    opened_on        DATE    NOT NULL,
    daily_capacity   INTEGER NOT NULL  -- samples processable per day
);

CREATE TABLE doctors (
    doctor_id        INTEGER PRIMARY KEY,
    doctor_name      TEXT    NOT NULL,
    speciality       TEXT    NOT NULL,
    hospital_name    TEXT,
    -- 'empanelled' doctors have a negotiated rate card; 'walk_in' means the
    -- patient arrived without a referral.
    referral_type    TEXT    NOT NULL CHECK (referral_type IN ('empanelled', 'independent', 'walk_in')),
    commission_pct   REAL    NOT NULL DEFAULT 0.0
);

CREATE TABLE patients (
    patient_id       INTEGER PRIMARY KEY,
    age_years        INTEGER NOT NULL,
    gender           TEXT    NOT NULL CHECK (gender IN ('M', 'F', 'O')),
    city             TEXT    NOT NULL,
    registered_on    DATE    NOT NULL,
    -- corporate/insurance patients are billed to a third party, which changes
    -- both the collection cycle and the realised margin.
    payer_type       TEXT    NOT NULL CHECK (payer_type IN ('self_pay', 'insurance', 'corporate'))
);

CREATE TABLE tests (
    test_code        TEXT    PRIMARY KEY,
    test_name        TEXT    NOT NULL,
    department       TEXT    NOT NULL,   -- Biochemistry, Haematology, Microbiology, ...
    sample_type      TEXT    NOT NULL,   -- Blood, Urine, Swab, ...
    list_price       REAL    NOT NULL,   -- rate-card price in INR
    -- variable_cost = reagents + consumables + outsourcing fee. Excludes fixed
    -- overhead, so "margin" below is CONTRIBUTION margin, not net profit.
    variable_cost    REAL    NOT NULL,
    promised_tat_hrs INTEGER NOT NULL,   -- SLA committed to the patient
    is_outsourced    INTEGER NOT NULL DEFAULT 0 CHECK (is_outsourced IN (0, 1))
);

-- -----------------------------------------------------------------------------
-- Transactional data
-- -----------------------------------------------------------------------------

CREATE TABLE orders (
    order_id         INTEGER PRIMARY KEY,
    patient_id       INTEGER NOT NULL REFERENCES patients (patient_id),
    doctor_id        INTEGER          REFERENCES doctors (doctor_id),  -- NULL = walk-in
    branch_id        INTEGER NOT NULL REFERENCES branches (branch_id),
    ordered_at       TIMESTAMP NOT NULL,
    priority         TEXT    NOT NULL CHECK (priority IN ('routine', 'urgent', 'stat')),
    home_collection  INTEGER NOT NULL DEFAULT 0 CHECK (home_collection IN (0, 1)),
    order_status     TEXT    NOT NULL CHECK (order_status IN ('completed', 'partially_reported', 'cancelled')),
    gross_amount     REAL    NOT NULL,  -- sum of list prices before discount
    discount_amount  REAL    NOT NULL DEFAULT 0.0,
    discount_reason  TEXT,              -- NULL when no discount applied
    net_amount       REAL    NOT NULL   -- gross_amount - discount_amount = amount billed
);

CREATE TABLE order_items (
    order_item_id    INTEGER PRIMARY KEY,
    order_id         INTEGER NOT NULL REFERENCES orders (order_id),
    test_code        TEXT    NOT NULL REFERENCES tests (test_code),
    -- The four-stage TAT pipeline. NULL means the stage was never reached.
    collected_at     TIMESTAMP,
    received_lab_at  TIMESTAMP,
    reported_at      TIMESTAMP,
    item_status      TEXT    NOT NULL CHECK (item_status IN ('reported', 'pending', 'sample_rejected', 'cancelled')),
    -- Populated only when item_status = 'sample_rejected'. Rejections force a
    -- recollection, so they are a direct cost and TAT driver.
    rejection_reason TEXT,
    is_recollection  INTEGER NOT NULL DEFAULT 0 CHECK (is_recollection IN (0, 1)),
    list_price       REAL    NOT NULL,  -- price snapshot at time of order
    variable_cost    REAL    NOT NULL   -- cost snapshot at time of order
);

CREATE TABLE payments (
    payment_id       INTEGER PRIMARY KEY,
    order_id         INTEGER NOT NULL REFERENCES orders (order_id),
    paid_at          TIMESTAMP NOT NULL,
    amount           REAL    NOT NULL,
    payment_mode     TEXT    NOT NULL CHECK (payment_mode IN ('cash', 'card', 'upi', 'insurance_claim', 'corporate_credit'))
);

-- -----------------------------------------------------------------------------
-- Indexes supporting the analysis queries
-- -----------------------------------------------------------------------------

CREATE INDEX idx_orders_branch_date  ON orders (branch_id, ordered_at);
CREATE INDEX idx_orders_doctor       ON orders (doctor_id);
CREATE INDEX idx_items_order         ON order_items (order_id);
CREATE INDEX idx_items_test          ON order_items (test_code);
CREATE INDEX idx_items_status        ON order_items (item_status);
CREATE INDEX idx_payments_order      ON payments (order_id);
