# 04 — Lifecycle authority (W3, closes F04, F05, F07 and R09)

## The bootstrap Job terminality

The predecessor read a nonzero failed-Pod count as a terminal failure. A
Job is TERMINAL when its `Complete` or `Failed` condition is true. A Job
that merely reports a nonzero failed-Pod count is RETRYING: it is still
active, and the predecessor classified it as inactive (R09).

| Observed evidence                       | Classification    | Witness |
| --------------------------------------- | ----------------- | ------- |
| The `Failed` condition is `True`        | Terminal failure  | C33     |
| The `Complete` condition is `True`      | Terminal success  | C33     |
| `failed=1, active=1`, no terminal condition | Still active (retrying) | C33 |
| No status at all                        | Pending           | C33     |

## The primary Lease is reconciled

The predecessor accepted the FIRST matching Lease, read its holder and
marked the result observed. There was no reconciliation of the expected
Lease name, of duplicate candidates, of the renewal time or of the holder
against the observed primary (R09).

The reconciliation is now explicit:

| Rule                                                          | Witness |
| ------------------------------------------------------------- | ------- |
| The expected Lease name is the Cluster name                    | C32     |
| Several candidate Leases are a conflict, not a first match      | C32     |
| The holder is compared with the observed primary                | C32     |
| The renew time and the lease duration are recorded              | C32     |
| A conflicting holder never yields a healthy topology            | C32     |

The Lease observation is a dedicated type (`LeaseObservation`) that carries
the name, the holder, the conflict flag, the candidate count, the renew
time and the duration.

## Every evidence flag is consumed

The predecessor set `evidence.bootstrapUnknown` and then never read it. An
unknown bootstrap state was therefore invisible in the classification
(R09).

Every flag that the classifier sets is now consumed by a meaningful
classification rule. The unknown bootstrap state yields `UNKNOWN`.

## Healthy topology must not be inferred from the absence of negative evidence

An incomplete observation never yields a healthy topology. A count mismatch
without an operator phase, a foreign Pod, an unobserved bootstrap state, a
conflicting Lease holder and an unreadiness that was never observed all
yield `UNKNOWN` or a degraded reading, never `HEALTHY`.
