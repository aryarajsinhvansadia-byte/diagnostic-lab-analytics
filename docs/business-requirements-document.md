# Business Requirements Document
## Sample Logistics Scheduling & TAT Control

| | |
|---|---|
| **Document ID** | BRD-OPS-2026-014 |
| **Version** | 1.2 |
| **Status** | Draft for sign-off |
| **Author** | Aryarajsinh Vansadia, Business Analyst |
| **Business sponsor** | Chief Operating Officer |
| **Date** | 2 August 2026 |
| **Related** | [Executive summary](../findings/executive-summary.md) · [Process flows](process-flows.md) · [KPI definitions](kpi-definitions.md) |

---

## 1. Purpose

This document defines the business requirements for changing how samples move
from collection centres to hub laboratories, and for the reporting needed to
manage turnaround time (TAT) on an ongoing basis.

It exists because an approved-in-principle request for **three additional lab
technicians** was found, on analysis, to target a stage of the process that is
not constrained. This BRD sets out the alternative.

## 2. Background

Patients and referring clinicians are given a committed turnaround time at the
point of order. Over the 18 months to June 2026, **25.9 % of tests missed that
commitment** — 8.2 % at hub laboratories against **43.3 % at collection
centres**.

Decomposing TAT into registration → transit → bench time showed that analytical
bench time is effectively constant across the network (9.5–10.1 h), while
transit time ranges from 0.3 h at a hub to 12.7 h at Bharuch. Bench time also
does not increase on the busiest days, which rules out laboratory capacity as
the cause.

The driver is the **fixed courier pickup schedule**. Each collection centre has
two or three pickups per day; samples drawn outside those windows wait. The
largest collection block of the day — the 07:00–09:00 fasting peak — falls
several hours before the first pickup.

Full evidence: [`analysis/01_tat_breach_diagnosis.sql`](../analysis/01_tat_breach_diagnosis.sql).

## 3. Business objectives

| Ref | Objective | Measure | Baseline | Target |
|---|---|---|---|---|
| BO-1 | Improve SLA adherence at collection centres | SLA adherence % | 56.7 % | ≥ 80 % within 2 quarters |
| BO-2 | Reduce average transit time at collection centres | Avg transit hours | 7.1 h | ≤ 3.5 h |
| BO-3 | Avoid unnecessary operating cost | Lab headcount added | 3 proposed | 0 |
| BO-4 | Make TAT performance visible and owned | Monthly TAT report | Not produced | Published by day 3 |

## 4. Scope

### 4.1 In scope

- Courier run scheduling for all five collection centres
- Sample cut-off times published to patients and referring clinicians
- Barcode scan events at pickup and at hub receipt (to make transit measurable)
- Monthly TAT and branch scorecard reporting
- Escalation rules for missed courier runs

### 4.2 Out of scope

- Laboratory analyser capacity, staffing and shift patterns
- The outsourced-test rate card *(covered separately in [`analysis/03`](../analysis/03_test_profitability.sql))*
- Home-collection phlebotomy routing *(dependent on this change; sequenced after)*
- Any change to the clinical validation or report authorisation process
- Renegotiation of the third-party logistics contract commercials

### 4.3 Assumptions

| ID | Assumption | If false |
|---|---|---|
| A-1 | The logistics vendor can add a run at ≤ the current per-run rate | Business case must be re-costed; benefit is unchanged |
| A-2 | Collection centres have barcode scanners capable of a despatch scan | Scanner procurement becomes a dependency |
| A-3 | Sample stability tolerates the revised holding windows for all test types | Affected tests need a documented exception list |
| A-4 | Volume distribution across the day remains broadly as observed | Run times need annual review |

### 4.4 Constraints

- No change to patient-facing promised TAT during the pilot — we improve
  performance against the existing commitment before considering a tighter one.
- Bharuch is 150 minutes from its hub; a same-day second run may not be
  physically achievable and is explicitly treated as a separate decision.

## 5. Stakeholders

| Stakeholder | Interest | Influence | Engagement approach |
|---|---|---|---|
| Chief Operating Officer | Sponsor; accountable for SLA | High | Decision maker; weekly during pilot |
| Centre Managers (×5) | Execute cut-off times, daily despatch | High | Consulted in design; own the change locally |
| Logistics vendor | Delivers the runs | Medium | Contract variation; SLA on run adherence |
| Lab Operations Head | Originally requested headcount | High | **Must be brought along** — this BRD reverses their proposal |
| Referring clinicians | Depend on report timeliness | Medium | Informed via account managers once pilot proves out |
| Finance | Funds the additional run | Medium | Business case review |
| IT / LIS vendor | Builds scan events and reporting | Medium | Delivery partner |

> The Lab Operations Head is the critical relationship. The analysis contradicts
> a position they have already taken publicly. The framing throughout has
> deliberately been *"the lab is performing well and is not the problem"* —
> which is what the data actually says.

## 6. Functional requirements

### 6.1 Courier scheduling

| ID | Requirement | Priority |
|---|---|---|
| FR-01 | The system shall support a configurable courier run schedule per collection centre, with a minimum of three runs per working day. | Must |
| FR-02 | At least one run shall depart between 09:30 and 10:30, to clear the morning fasting-sample peak. | Must |
| FR-03 | The last run of the day shall depart no earlier than 30 minutes after the centre's published sample cut-off time. | Must |
| FR-04 | Run schedules shall be maintainable by an authorised operations user without a code release. | Should |
| FR-05 | The system shall support centre-specific schedules; Bharuch shall be configurable independently of the Vadodara centres. | Must |

### 6.2 Sample tracking

| ID | Requirement | Priority |
|---|---|---|
| FR-06 | Every sample shall be barcode-scanned at despatch from the collection centre, recording timestamp and user. | Must |
| FR-07 | Every sample shall be barcode-scanned on receipt at the hub laboratory, recording timestamp and user. | Must |
| FR-08 | The system shall calculate and store transit time as the interval between the despatch and receipt scans. | Must |
| FR-09 | A sample not receipt-scanned within 4 hours of despatch shall raise an exception to the centre manager and hub supervisor. | Must |
| FR-10 | The system shall record a reason code when a scheduled courier run is missed. | Should |

### 6.3 Cut-off communication

| ID | Requirement | Priority |
|---|---|---|
| FR-11 | Each collection centre shall have a published sample cut-off time, visible at the counter and on the booking confirmation. | Must |
| FR-12 | Where a sample is accepted after the cut-off, the system shall display and record the adjusted expected report time before the patient leaves. | Must |
| FR-13 | Order confirmations shall state the expected report date-time, not a generic duration. | Should |

### 6.4 Reporting

| ID | Requirement | Priority |
|---|---|---|
| FR-14 | A monthly branch scorecard shall report SLA adherence, average transit time, average bench time and rejection rate per centre. | Must |
| FR-15 | TAT shall be reportable decomposed into registration, transit and bench stages. | Must |
| FR-16 | SLA adherence shall be measured against each test's own promised TAT, never against a single network-wide threshold. | Must |
| FR-17 | Courier run adherence (runs completed ÷ runs scheduled) shall be reported per centre per month. | Should |
| FR-18 | Reports shall be available by working day 3 of the following month. | Should |

> **FR-16 exists because of a specific error the analysis nearly made.**
> Microbiology has the longest absolute turnaround of any department (76 h
> average) because cultures require incubation. Ranked by raw hours it looks
> like the worst performer. Measured against its own promised TAT it runs at a
> ratio of 0.88 — one of the *best*-performing departments. A flat threshold
> would have sent an improvement team to the wrong department.

## 7. Non-functional requirements

| ID | Requirement |
|---|---|
| NFR-01 | Scan events shall be recorded within 2 seconds of scan under normal network conditions. |
| NFR-02 | Scanning shall continue to function during a network outage, queuing events locally and syncing on reconnection. Loss of connectivity must never block sample despatch. |
| NFR-03 | Scan event history shall be retained for 36 months to support trend analysis. |
| NFR-04 | Schedule configuration changes shall be auditable: who changed what, when. |
| NFR-05 | Reporting queries shall return within 10 seconds over 24 months of history. |

## 8. Acceptance criteria (business-level)

The change is accepted when, over one full month following pilot go-live at a
single collection centre:

1. Average transit time at the pilot centre is **≤ 3.5 hours**.
2. SLA adherence at the pilot centre is **≥ 80 %**.
3. **100 %** of samples have both a despatch and a receipt scan.
4. Courier run adherence is **≥ 95 %**.
5. The branch scorecard is produced from system data with no manual compilation.
6. No increase in sample rejection rate attributable to revised holding windows.

## 9. Risks

| ID | Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|---|
| R-1 | Additional courier run costs more than the benefit justifies | Medium | Medium | Cost the run before rollout; pilot at one centre first |
| R-2 | Longer holding windows degrade sample integrity for sensitive assays | Low | **High** | Clinical sign-off on stability per test type before go-live (A-3) |
| R-3 | Staff bypass the despatch scan under time pressure | Medium | High | Exception report (FR-09) makes gaps visible within 4 hours |
| R-4 | Lab Operations Head resists a conclusion that reverses their proposal | **High** | Medium | Co-present the findings; frame as evidence the lab is performing well |
| R-5 | Bharuch cannot achieve target on a single daily run | High | Low | Explicitly excluded from the 3.5 h target; separate decision |
| R-6 | Improvement is attributed to this change when it was seasonal | Medium | Low | Compare pilot centre against a matched control centre, not against its own history |

## 10. Open questions

| ID | Question | Owner | Needed by |
|---|---|---|---|
| OQ-1 | What is the marginal cost of a third daily run per centre? | Finance / Logistics | Before business case sign-off |
| OQ-2 | Which assays have a documented stability limit under 6 hours? | Lab Quality | Before pilot go-live |
| OQ-3 | Do current scanners support offline queuing (NFR-02)? | IT | Before build |
| OQ-4 | Is there an existing contractual SLA on courier run adherence? | Procurement | Before vendor conversation |

## 11. Document control

| Version | Date | Author | Change |
|---|---|---|---|
| 0.1 | 2026-07-14 | A. Vansadia | Initial draft after TAT analysis |
| 1.0 | 2026-07-22 | A. Vansadia | Added NFRs and risk register following IT review |
| 1.1 | 2026-07-29 | A. Vansadia | FR-16 added after the Microbiology ranking issue was identified |
| 1.2 | 2026-08-02 | A. Vansadia | Bharuch scoped out of the transit target; R-5, R-6 added |
