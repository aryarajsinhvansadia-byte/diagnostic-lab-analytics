# KPI Definitions

Every metric used in this project is defined once, here, and implemented once,
in [`analysis/05_kpi_monthly_trend.sql`](../analysis/05_kpi_monthly_trend.sql).

The purpose of a document like this is narrow but important: it stops two teams
reporting "turnaround time" from two different formulas and then arguing about
whose number is right in a meeting that should have been about the courier
schedule.

---

## Operational metrics

### SLA Adherence %

> Share of reported tests delivered within the turnaround time promised for
> **that specific test**.

```
SLA Adherence % = reported tests where (reported_at - ordered_at) <= promised_tat_hrs
                  ---------------------------------------------------------------  x 100
                                    all reported tests
```

| Aspect | Decision | Rationale |
|---|---|---|
| Clock starts | `ordered_at`, not `collected_at` | The patient's experience begins at registration. Starting at collection would hide the queue. |
| Clock stops | `reported_at` (validated release) | Not the analyser result time — an unvalidated result is not a report. |
| Threshold | Each test's own `promised_tat_hrs` | **Critical.** See the note below. |
| Excludes | Cancelled orders, pending and rejected items | Rejected samples are counted separately under Rejection Rate to avoid double-penalising. |

> **Why a per-test threshold, not a flat one.**
> Microbiology averages 76 hours end-to-end because cultures need incubation —
> the longest of any department. Against a flat network threshold it ranks worst.
> Against its own SLA it runs at a ratio of 0.88 and is one of the best
> performers. A flat threshold would send an improvement team to a department
> that is already beating its commitment. This is encoded as FR-16 in the BRD.

**Current value:** 74.1 % network · 91.8 % hub labs · 56.7 % collection centres

---

### TAT Stage Times

End-to-end TAT decomposed into three independently owned stages.

| Stage | Formula | Owner |
|---|---|---|
| Registration | `collected_at - ordered_at` | Centre Manager |
| Transit | `received_lab_at - collected_at` | Logistics vendor |
| Bench | `reported_at - received_lab_at` | Lab Operations Head |

Reported as an **average in hours**, always all three together. Reporting
end-to-end TAT alone is what allowed a logistics problem to be misdiagnosed as a
capacity problem for as long as it was.

**Current value (avg hrs):** Hub 1.1 / 0.3 / 9.6 · Collection centre 0.8 / 7.1 / 10.0

---

### Sample Rejection Rate %

```
Rejection Rate % = items with status 'sample_rejected' / all collected items x 100
```

Denominator is **all** collected items, not just reported ones — otherwise
rejecting more samples would improve the score.

Segmented by branch **and** collection mode (home vs at-centre), because home
collection carries roughly triple the at-centre rate and mixing them conceals it.

**Current value:** 4.84 % network · 13.2 % Waghodia home collection

---

### Courier Run Adherence %

```
Run Adherence % = courier runs completed / courier runs scheduled x 100
```

New metric — cannot be produced today because there is no despatch scan.
Requires FR-06 and FR-10. Target ≥ 95 %.

---

## Commercial metrics

### Revenue Leakage %

> The share of billed revenue that never becomes cash.

```
Leakage % = (billed net_amount - sum of payments received) / billed net_amount x 100
```

**Always report segmented by payer type.** The unsegmented number is
approximately 9 % at every single branch, which makes it look like an
unavoidable structural cost. Split by payer it is 21.7 % insurance, 16.4 %
corporate, 2.5 % self-pay — three separate problems with three different owners.

> **Lag warning.** Insurance settles in ~61 days and corporate in ~74. Orders
> from the most recent quarter have not had time to be paid, so recent-month
> leakage is overstated — it reads as 31 % in June 2026 purely as an artefact.
> **Report this metric lagged by one quarter, or on a cohort basis.** Do not
> trend the raw monthly figure.

**Current value:** 8.9 % overall (18-month view)

---

### Discount Rate %

```
Discount Rate % = total discount_amount / total gross_amount x 100
```

Reported alongside a breakdown by `discount_reason`. The reason-code split is
where the control weakness shows: every code averages 11–12 % except
`management_approval` at 22.3 %.

**Current value:** 4.0 % network · `management_approval` 22.3 % avg depth

---

### Contribution Margin %

```
Contribution Margin % = (list_price - variable_cost) / list_price x 100
```

**Contribution, not net profit.** Variable cost is reagents, consumables and
outsourcing fees only. Fixed overhead — rent, salaried staff, equipment leases —
is deliberately excluded.

> **Why this definition matters commercially.** Allocating fixed overhead per
> test and then discontinuing anything that looks unprofitable is the standard
> way to destroy a lab's P&L: the overhead does not disappear, it just spreads
> across less volume, which makes the next tier of tests look unprofitable too.
> Any test with positive contribution is worth running.

A second variant, **realised** contribution margin, allocates order-level
discounts down to test level in proportion to list price. Rate-card margin is
the ceiling; realised margin is what actually landed.

**Current value:** 58.7 % blended · outsourced tests materially below in-house

---

### Referral Concentration

```
Top-N Concentration % = revenue from top N referrers / total referred revenue x 100
```

Reported as top-1, top-3 and top-10. Tracked as a **risk indicator**, not a
performance target — there is no "good" number, only a level of exposure the
business has decided it is comfortable carrying.

**Current value:** Top-1 12.0 % · Top-3 24.3 %

---

## Metrics deliberately not used

| Metric | Why not |
|---|---|
| Average end-to-end TAT alone | Hides which stage is failing; the single biggest reason this problem persisted |
| Tests per technician per day | Would reinforce the capacity framing the analysis disproved |
| Revenue per branch (unadjusted) | Collection centres bill at their own site but consume hub capacity; rewards the wrong behaviour |
| Net profit per test | Requires arbitrary overhead allocation — see Contribution Margin above |
| Median TAT | Would look better than the mean, but the SLA is a threshold, not a central-tendency question |
