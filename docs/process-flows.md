# Process Flows — Sample Journey

Supports [BRD-OPS-2026-014](business-requirements-document.md).

---

## 1. As-is: sample journey from a collection centre

The shaded steps are where elapsed time accumulates without any value being
added to the sample. Together they account for **3.2 to 12.7 hours** depending
on the centre — against 10.0 hours of actual analytical work.

```mermaid
flowchart TD
    A[Patient arrives at collection centre] --> B[Registration & order entry]
    B --> C[Sample drawn by phlebotomist]
    C --> D{Sample acceptable?}
    D -- No --> E[Reject & recall patient]
    E --> C
    D -- Yes --> F[Sample placed in holding box]

    F --> W1[/"WAIT: until next scheduled courier run"/]
    W1 --> G{Courier run occurs?}
    G -- "Missed<br/>(34% at Waghodia)" --> W2[/"WAIT: until following run"/]
    W2 --> G
    G -- Yes --> H[Sample loaded — no scan recorded]

    H --> W3[/"TRANSIT to hub lab"/]
    W3 --> I[Arrival at hub — no scan recorded]
    I --> J[Sample sorted & accessioned]
    J --> K[Analysis on bench]
    K --> L[Result validated by pathologist]
    L --> M[Report released to patient & referrer]

    style W1 fill:#fde68a,stroke:#b45309,color:#000
    style W2 fill:#fca5a5,stroke:#b91c1c,color:#000
    style W3 fill:#fde68a,stroke:#b45309,color:#000
    style E fill:#fecaca,stroke:#b91c1c,color:#000
```

### Problems visible in the as-is flow

| # | Problem | Evidence |
|---|---|---|
| 1 | Holding time is unbounded — it depends entirely on when the next run happens | Transit 0.3 h at hubs vs 12.7 h at Bharuch |
| 2 | The 07:00–09:00 fasting peak, the largest volume block of the day, falls hours before the first run | 07:00 draws breach 55.7 % vs 22.5 % at 10:00 |
| 3 | Samples drawn after the last run sit overnight | 19:00 draws average 16.7 h transit |
| 4 | Missed runs compound the wait and nothing detects them | Waghodia misses ~34 % of scheduled pickups |
| 5 | **No despatch or receipt scan** — transit time cannot be measured in the live system at all | The stage analysis was only possible retrospectively |
| 6 | Rejected samples loop back to draw with no recorded cost | 2,385 rejections, ₹4.29 L direct cost |

> Problem 5 is the reason this went undiagnosed for so long. The operational
> system could report end-to-end TAT but could not attribute it to a stage, so
> every delay was implicitly blamed on the lab.

---

## 2. To-be: with scheduled runs, scan events and exception handling

```mermaid
flowchart TD
    A[Patient arrives at collection centre] --> B[Registration & order entry]
    B --> CO{Before published<br/>cut-off time?}
    CO -- No --> CO2[Show adjusted report time<br/>& record patient acknowledgement]
    CO2 --> C
    CO -- Yes --> C[Sample drawn by phlebotomist]

    C --> D{Sample acceptable?}
    D -- No --> E[Reject, record reason code, recall patient]
    E --> C
    D -- Yes --> S1[/"DESPATCH SCAN — timestamp + user"/]

    S1 --> W1[Holding — max 2h to next run]
    W1 --> G{Courier run occurs<br/>on schedule?}
    G -- No --> X1[Missed-run reason code<br/>+ escalation to centre manager]
    X1 --> G
    G -- Yes --> H[Sample loaded]

    H --> W3[/"TRANSIT to hub lab"/]
    W3 --> S2[/"RECEIPT SCAN — timestamp + user"/]
    S2 --> TM{Receipt scan within<br/>4h of despatch?}
    TM -- No --> X2[Exception raised to<br/>centre manager + hub supervisor]
    TM -- Yes --> J[Sample sorted & accessioned]
    X2 --> J

    J --> K[Analysis on bench]
    K --> L[Result validated by pathologist]
    L --> M[Report released to patient & referrer]
    M --> R[(Transit time written<br/>to branch scorecard)]

    style S1 fill:#bbf7d0,stroke:#15803d,color:#000
    style S2 fill:#bbf7d0,stroke:#15803d,color:#000
    style X1 fill:#fed7aa,stroke:#c2410c,color:#000
    style X2 fill:#fed7aa,stroke:#c2410c,color:#000
    style R fill:#bfdbfe,stroke:#1d4ed8,color:#000
    style CO2 fill:#e9d5ff,stroke:#7e22ce,color:#000
```

### What changed and why

| Change | Requirement | Addresses |
|---|---|---|
| Third daily run; first run re-timed to 09:30–10:30 | FR-01, FR-02 | Problems 1, 2 |
| Last run departs ≥ 30 min after cut-off | FR-03 | Problem 3 |
| Missed-run reason code + escalation | FR-10 | Problem 4 |
| Despatch and receipt scans | FR-06, FR-07 | Problem 5 |
| 4-hour unreceipted-sample exception | FR-09 | Problems 4, 5 |
| Published cut-off + adjusted report time | FR-11, FR-12 | Problem 3, patient expectation |
| Rejection reason codes feed the scorecard | FR-14 | Problem 6 |

---

## 3. Escalation path for an unreceipted sample

Covers FR-09. The intent is that a sample can never be silently lost between a
collection centre and a hub — the current process has no such guarantee.

```mermaid
sequenceDiagram
    autonumber
    participant CC as Collection Centre
    participant LIS as Lab System
    participant CM as Centre Manager
    participant HS as Hub Supervisor
    participant COO as Operations

    CC->>LIS: Despatch scan (sample ID, timestamp)
    LIS->>LIS: Start 4-hour transit timer

    alt Receipt scan within 4 hours
        Note over LIS: Normal path
        LIS->>LIS: Record transit time, close timer
    else No receipt scan after 4 hours
        LIS->>CM: Exception alert — sample not received
        LIS->>HS: Exception alert — sample not received
        CM->>CC: Confirm sample left the centre
        HS->>HS: Physical search of receiving area

        alt Sample located
            HS->>LIS: Late receipt scan + reason code
        else Sample not located after 2 hours
            HS->>COO: Escalate as lost sample
            COO->>CC: Initiate patient recall
        end
    end

    LIS->>LIS: Write outcome to branch scorecard
```

---

## 4. Stage ownership

Making each stage owned by a named role is the organisational half of the fix.
At present every delay lands on the laboratory regardless of where it occurred.

| Stage | Measured as | Owner | Target |
|---|---|---|---|
| Registration | `ordered_at` → `collected_at` | Centre Manager | ≤ 1.0 h |
| Holding | `collected_at` → despatch scan | Centre Manager | ≤ 2.0 h |
| Transit | Despatch scan → receipt scan | Logistics vendor | ≤ 1.5 h |
| Bench | `received_lab_at` → `reported_at` | Lab Operations Head | Per test SLA |

> Under the as-is process the Lab Operations Head is accountable for a number
> they can only influence for the final stage. That is the structural reason the
> original proposal was for lab headcount.
