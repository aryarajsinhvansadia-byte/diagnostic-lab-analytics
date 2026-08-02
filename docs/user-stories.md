# User Stories — Sample Logistics & TAT Control

Delivery-level breakdown of [BRD-OPS-2026-014](business-requirements-document.md).
Acceptance criteria are written in Given/When/Then so they can be lifted
directly into test cases.

**Estimation:** story points, modified Fibonacci, team-relative.

---

## Epic 1 — Sample tracking (make transit measurable)

> Nothing else in this BRD can be verified until transit time exists as a
> measured quantity. This epic is a hard dependency for Epics 2 and 4.

---

### US-01 — Despatch scan at the collection centre
**3 points** · Must · *FR-06*

**As a** collection centre technician
**I want** to scan each sample as it leaves the centre
**So that** the time it left is recorded and the centre's handover is evidenced

**Acceptance criteria**

```gherkin
Given I am logged in at a collection centre workstation
When I scan a valid sample barcode in the Despatch screen
Then the system records the sample ID, timestamp and my user ID
And the sample status changes to "In Transit"
And the sample appears in the outbound manifest for the current courier run

Given I scan a barcode that does not match a registered sample
When the scan is submitted
Then the system rejects the scan with "Sample not recognised"
And no despatch record is created

Given a sample has already been despatch-scanned
When I scan it a second time
Then the system warns "Already despatched at <time>" and does not duplicate the record
```

---

### US-02 — Receipt scan at the hub laboratory
**3 points** · Must · *FR-07, FR-08*

**As a** hub laboratory receiving technician
**I want** to scan each sample as it arrives
**So that** transit time is calculated automatically rather than estimated

**Acceptance criteria**

```gherkin
Given a sample has a despatch scan
When I scan it on the hub Receiving screen
Then the system records the receipt timestamp and my user ID
And transit time is calculated as receipt timestamp minus despatch timestamp
And the sample status changes to "Received"

Given a sample arrives with NO despatch scan
When I scan it on the Receiving screen
Then the system accepts the sample so processing is never blocked
And flags it as "Received without despatch scan" on the daily exception report
```

> The second criterion is deliberate. A hard block would push staff to work
> around the system under time pressure, and a sample sitting unprocessed is
> worse than a sample with incomplete audit data.

---

### US-03 — Offline scanning
**5 points** · Must · *NFR-02*

**As a** collection centre technician working through a network outage
**I want** scanning to keep working
**So that** despatch is never delayed by connectivity

**Acceptance criteria**

```gherkin
Given the workstation has lost its connection to the LIS
When I scan a sample for despatch
Then the scan is queued locally with its true timestamp
And the screen shows an "Offline — N scans queued" indicator

Given queued scans exist
When connectivity is restored
Then all queued scans sync automatically within 60 seconds
And each retains its ORIGINAL scan timestamp, not the sync time
And the operator sees a confirmation of how many scans synced
```

---

### US-04 — Unreceipted sample exception
**5 points** · Must · *FR-09*

**As a** centre manager
**I want** to be alerted when a despatched sample has not arrived
**So that** a lost sample is found the same day rather than discovered by the patient

**Acceptance criteria**

```gherkin
Given a sample was despatch-scanned more than 4 hours ago
And it has no receipt scan
When the exception job runs
Then an alert is sent to the originating centre manager and the hub supervisor
And the sample appears on the Unreceipted Samples dashboard

Given an alerted sample is subsequently receipt-scanned
When the receipt is recorded
Then the exception closes automatically
And the resolution time is recorded for reporting

Given a sample remains unreceipted 2 hours after the first alert
When the exception job runs again
Then it escalates to Operations as a suspected lost sample
```

---

## Epic 2 — Courier scheduling

---

### US-05 — Configurable run schedule per centre
**5 points** · Must · *FR-01, FR-04, FR-05*

**As an** operations administrator
**I want** to configure courier run times for each centre independently
**So that** schedules can be tuned without a software release

**Acceptance criteria**

```gherkin
Given I have the Operations Administrator role
When I open Courier Schedule Configuration
Then I can view, add, edit and remove run times per collection centre
And each centre's schedule is independent of every other centre

When I save a schedule with fewer than 3 runs for a Vadodara centre
Then the system blocks the save with "Minimum 3 runs required" (FR-01)

When I save a schedule where no run departs between 09:30 and 10:30
Then the system blocks the save with "A morning run is required to clear the fasting peak" (FR-02)

When I save any schedule change
Then the previous version, my user ID and the timestamp are written to the audit log (NFR-04)
```

> Bharuch is exempt from the 3-run minimum by configuration — a 150-minute
> one-way journey makes a third run physically impractical. This is why FR-05
> requires per-centre independence rather than one global schedule.

---

### US-06 — Missed run capture
**3 points** · Should · *FR-10, FR-17*

**As a** centre manager
**I want** to record when a scheduled courier run did not happen
**So that** vendor performance is evidenced rather than anecdotal

**Acceptance criteria**

```gherkin
Given a scheduled run time has passed
And no samples were despatch-scanned against that run
When I open the Runs screen
Then the run is listed as "Not confirmed" and I am prompted for a reason code

When I select a reason code from [vehicle unavailable, driver absent, weather, centre not ready, other]
Then the missed run is recorded against the vendor
And it is excluded from the numerator of Courier Run Adherence

Given a full month of run data
When the branch scorecard is generated
Then Courier Run Adherence is shown as runs completed / runs scheduled per centre
```

---

## Epic 3 — Patient expectation management

---

### US-07 — Published sample cut-off time
**2 points** · Must · *FR-11*

**As a** patient booking a test
**I want** to know the cut-off time for same-day processing
**So that** I can choose when to come in

**Acceptance criteria**

```gherkin
Given a collection centre has a configured cut-off time
When a patient views the booking confirmation or the counter display
Then the centre's cut-off time is shown in plain language
And it reflects the current courier schedule automatically
```

---

### US-08 — Adjusted report time for after-cut-off samples
**5 points** · Must · *FR-12, FR-13*

**As a** front-desk operator
**I want** the system to show the true expected report time for a late sample
**So that** the patient is told the real answer at the counter rather than chasing us later

**Acceptance criteria**

```gherkin
Given the current time is after the centre's cut-off
When I register an order
Then the system displays the adjusted expected report date-time
And requires me to confirm the patient was informed before the order can be saved
And stores both the original and adjusted expected times

Given an order is placed before the cut-off
When I register it
Then the standard expected report time is shown with no additional confirmation step

Given any order is confirmed
When the confirmation is issued
Then it states an expected report DATE AND TIME, not a duration such as "within 24 hours"
```

> The last criterion comes directly from the analysis. "Within 24 hours" is
> unfalsifiable to a patient standing at a counter at 19:00, whose sample will
> genuinely not reach a bench for 16.7 hours.

---

## Epic 4 — Reporting

---

### US-09 — Branch scorecard
**8 points** · Must · *FR-14, FR-15, FR-17, FR-18*

**As the** Chief Operating Officer
**I want** a monthly scorecard per branch
**So that** each stage owner is accountable for the stage they control

**Acceptance criteria**

```gherkin
Given a completed calendar month
When the scorecard is generated
Then each branch shows SLA adherence %, average registration / transit / bench hours,
     rejection %, courier run adherence % and billed value
And TAT is broken into its three stages, never shown only end-to-end (FR-15)
And the report is available by working day 3 (FR-18)
And it is produced from system data with no manual compilation

Given the scorecard is generated
When SLA adherence is calculated
Then each test is compared against ITS OWN promised TAT, not a flat threshold (FR-16)
```

---

### US-10 — Payer-segmented leakage report
**5 points** · Should

**As the** Finance Manager
**I want** revenue leakage split by payer type
**So that** each of the three underlying problems has an owner

**Acceptance criteria**

```gherkin
Given a reporting period
When the leakage report is generated
Then billed, collected and gap are shown separately for self-pay, insurance and corporate
And orders with no payment record are counted and valued separately

Given the reporting period includes the most recent quarter
When the report is displayed
Then a lag warning states that insurance (~61 days) and corporate (~74 days)
    receivables are not yet mature and recent leakage is overstated
```

> US-10's second criterion exists because the raw monthly trend shows leakage
> spiking to 31 % in the latest month. That is a settlement-lag artefact, not a
> collapse in collections, and a report that omits the warning will cause a
> false alarm the first time it is circulated.

---

## Delivery sequence

| Sprint | Stories | Rationale |
|---|---|---|
| 1 | US-01, US-02 | Nothing is measurable until scans exist |
| 2 | US-03, US-04 | Harden scanning, then trust the data |
| 3 | US-05, US-06 | Change the schedule once transit can be verified |
| 4 | US-07, US-08 | Patient-facing change, after operations are stable |
| 5 | US-09, US-10 | Reporting last — it measures everything above |

**Total: 44 points across 5 sprints.**

> Reporting is deliberately last. Building the scorecard first would produce a
> dashboard fed by estimated transit times, which is how the original
> misdiagnosis happened.
