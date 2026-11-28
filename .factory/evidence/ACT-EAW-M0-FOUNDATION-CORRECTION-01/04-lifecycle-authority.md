# 04 — Lifecycle authority (W3, closes F04, F05 and F07)

## Primary authority

The current-primary and target-primary memberships are now independent facts
rather than competing classifications:

```nim
isCurrentPrimary*: ObservedBool
isTargetPrimary*: ObservedBool
```

`roleOf` gives the current primary precedence, so an instance that is both
the current and the target primary is reported as `PRIMARY`. The other
instance keeps its own membership fact. The two facts never overwrite each
other.

### The claimed primary must be reconciled

A nonempty primary string is no longer evidence. The classifier now walks
the observed instances and requires a matching instance whose ownership is
`esObserved`:

```nim
var associated = false
for inst in cluster.instances:
  if inst.identity.instanceName != evidence.currentPrimary:
    continue
  if inst.ownedByCluster.state != esObserved:
    associated = false
    break
  associated = true
if not associated:
  evidence.primaryUnassociated = true
```

The synthetic counterexample from the review:

```
Desired instances: 3
Observed Pods:     postgres-2, postgres-3, postgres-4
All Pods:          Ready
All roles:         Replica
Current primary:   postgres-1
Target primary:    postgres-1
Phase:             Cluster in healthy state
```

now yields `UNKNOWN`, not `HEALTHY`.

## Bootstrap authority

The classifier no longer matches a container name list. It uses the actual
execution state:

| Actual evidence                             | Classification    |
| --------------------------------------------- | ----------------- |
| Active bootstrap Job                          | Bootstrapping     |
| Successfully completed Job                    | Not bootstrapping |
| Failed Job                                    | Bootstrap failure |
| Pending `bootstrap-instance`                  | Bootstrapping     |
| Running `bootstrap-instance`                  | Bootstrapping     |
| Successfully completed `bootstrap-instance`   | Not bootstrapping |
| Conflicting bootstrap evidence                | Unknown           |
| Bootstrap status unavailable                  | Unknown           |

A traditional bootstrap Job is only active while it is actually executing:
`status.succeeded > 0` and `status.failed > 0` both end the bootstrap, and a
Job with no status at all is pending rather than running.

A bootstrap Job stays a Job. It is never fabricated into an instance Pod,
because that would give the Job an ambiguous identity. The predecessor
created a synthetic `InstanceObservation` with a Job reference in `podRef`.

Only **init containers** are bootstrap evidence. The predecessor also added
the regular and the ephemeral container names to the init container list,
which made an ordinary `postgres` container a bootstrap candidate.

## Fencing and lifecycle authority

| Fact                              | Correction                                                       |
| --------------------------------- | ---------------------------------------------------------------- |
| Malformed fencing annotation      | `esConflicting`, never an empty list. The lifecycle becomes `UNKNOWN`. |
| Wildcard fencing `["*"]`          | Applies to every instance.                                        |
| Instance fencing                  | Derived from the fencing evidence, not a hard-coded `false`.       |
| Pod deletion timestamp            | Populated and honoured. A terminating instance is never healthy.    |
| Primary Lease                     | The lease evidence is preserved and reconciled against the primary. |
| Operator version                  | Selects the capability contract.                                   |
| Reconciliation generation         | Carries its own evidence authority.                                |
| Native divergence capability      | The absence of entries is not the absence of divergence.           |
| Missing ownership                 | Receives the same lifecycle treatment as conflicting ownership.    |

### The capability model

```nim
CapabilityLevel* = enum
  csSupported
  csUnsupported
  csUnknown
```

`src/eaw/domain/compatibility.nim` selects the level from the observed
operator version. An **unknown or unparsable operator version yields
`csUnknown` for every capability**. EAW may then still observe
conservatively, but it never claims that a capability is present.

This makes the model genuinely *version aware*: it selects a runtime
contract, instead of merely carrying knowledge gathered from several
releases.

## Regression witnesses

| Witness | Behaviour                                                    |
| ------- | ------------------------------------------------------------ |
| C09     | A claimed primary absent from the Pods yields unknown.         |
| C10     | Conflicting primary roles yield unknown.                       |
| C11     | Current and target primary memberships coexist.               |
| C12     | A completed bootstrap Job does not imply an active bootstrap.  |
| C14     | A completed init container does not imply an active bootstrap. |
| C15     | The actual CNPG bootstrap representation is understood.         |
| C16     | A malformed fencing annotation cannot mean unfenced.           |
| C17     | Wildcard fencing applies to every affected instance.           |
| C18     | A terminating instance is not a healthy stable instance.       |
| C19     | A lease and primary conflict is preserved.                     |
| C20     | Unsupported divergence detection is not an observed absence.   |
| A19     | Malformed fencing evidence cannot mean unfenced.               |

## A test that encoded an incorrect expectation

The predecessor asserted:

```nim
harness.checkEqual("T22",
  "a malformed fenced annotation yields no instances",
  parseFencedInstances("not json").len, 0)
```

The count is still zero, but the assertion no longer claims that a
malformed annotation is a valid reading. The predecessor test preserved the
unsafe interpretation; the corrected test asserts that the value is **not
well formed**.
