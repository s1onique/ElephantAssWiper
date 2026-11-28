# 04 — The diagnostic authority

## The independent completeness

The entry assessment used ONE `incomplete` flag for every dimension, and
derived the health from the ABSENCE of a finding. The assessment now
tracks the completeness of every dimension SEPARATELY:

```
replication_evidence_complete
archive_evidence_complete
storage_evidence_complete
recoverability_evidence_complete
```

The health of a dimension is established from SUFFICIENT POSITIVE
EVIDENCE. The required dispositions:

| Scenario | Disposition |
| -------- | ----------- |
| Empty telemetry | Unknown |
| Missing expected replica | Replication incomplete |
| Missing archive metrics | Archive unknown |
| Historical failures | Historical failure finding, INFORMATIONAL |
| Positive archive backlog | Backlog observed |
| Active physical slot with small retention | Informational |
| Inactive managed slot with significant retention | Investigation |
| Unattributed physical slot | Retention observed, consumer unknown |
| Plugin backup with deprecated native metrics | Recoverability unknown |
| Missing WAL capacity | Storage ratio unknown |
| Replica lag and its retaining slot | Related symptoms, not two proven independent causes |

## The thresholds

Every threshold is now ACTUALLY CONSUMED by a rule.

| Threshold | Unit | Consumed by |
| --------- | ---- | ------------ |
| `replayLagSeconds` | seconds | the replay lag rule |
| `flushLagSeconds` | seconds | the flush lag rule |
| `replayLagBytes` | bytes | the outstanding WAL distance rule |
| `slotRetentionBytes` | bytes | the slot severity rule |
| `archiveFailureSeconds` | seconds | the current failure rule |
| `walOccupancyFraction` | fraction | the WAL share rule |

The slot severity is now the threshold applied:

```nim
let aboveThreshold = slot.retentionDistance.value > policy.slotRetentionBytes
let severity = if aboveThreshold: fsInvestigation else: fsInformation
```

A slot below the threshold is INFORMATIONAL. A slot above it is an
investigation. The predecessor reported ANY positive distance with
investigation severity.

## The outstanding WAL distance

The lag TIME and the outstanding WAL DISTANCE are DIFFERENT facts. The
lag time describes a recent processing latency and does not predict the
catch-up time; the distance is the outstanding WAL. The policy carries
both thresholds, and the distance is assessed separately.

## The archive backend authority

The archive backend is read from the cluster configuration, and an
UNKNOWN backend carries NO authority:

| Backend | Authority |
| ------- | --------- |
| `NATIVE_BARMAN` | the native metrics apply |
| `BARMAN_CLOUD_PLUGIN` | the deprecated native metrics do NOT apply |
| `OTHER_PLUGIN` | the deprecated native metrics do NOT apply |
| `CONFLICTING_CONFIGURATION` | incomplete |
| `ARCHIVE_DISABLED` | incomplete |
| `UNKNOWN` | incomplete |

The rules live in `src/eaw/domain/telemetry_archive.nim`, so that the
deprecated metrics and the backend authority are decided in ONE place.

## The historical failure counter

The failure counter counts the failures within the CURRENT STATISTICS
EPOCH of PostgreSQL. It is therefore a HISTORICAL fact:

```nim
result.findings.add(DiagnosticDetail(
  finding: dfArchiveFailureObserved,
  severity: fsInformation,
  detail: "the archiver recorded failed attempts in the current statistics epoch", …))
```

It is INFORMATIONAL, and it never makes the archiving degraded. The
CURRENT evidence of a failure is the time since the last failed
archival, which the upstream exporter publishes as
`seconds_since_last_failure`.

## The recoverability

Two observed ZEROS establish NOTHING: a zero is exactly what the
deprecated metric reports before the first backup completed. The
recoverability is established only by a NON-ZERO point that the
configured backend actually produces, and a plugin backend establishes
nothing from the deprecated metrics at all.

## The retention mechanisms

`MULTIPLE_RETENTION_CAUSES` requires GENUINELY DISTINCT retention
mechanisms. A slow replica and the slot that RETAINS ITS OWN WAL are two
SYMPTOMS of one mechanism.

`slotRetentionBelongsToLaggingReplica` decides the question: every
retaining slot of the instance must belong to a replica that is itself
lagging. An unattributed slot, and a slot of a replica that is not
lagging, are independent mechanisms.

## The slot owner and the slot consumer

The slot OWNER is the instance that exposes the slot. The slot CONSUMER
is the standby that uses it. The two are modelled separately:

* `SlotTelemetry.managed` — whether the slot is a MANAGED slot of the
  operator. The managed slots carry the configurable `_cnpg_` prefix.
* `SlotTelemetry.consumerPodUid` — the identity of the consumer, when it
  could be established.

The consumer is resolved by the operator naming convention AND by the
requirement that the consumer be a UNIQUE instance of the collection. An
ambiguous or unresolved consumer is NOT an established consumer.

The upstream fixture was corrected accordingly: the managed slot
`_cnpg_elephant_3` lives on the PRIMARY and is consumed by the standby
`elephant-3`.

## The identity binding

The binding is POSITIVE. It starts unproven and is earned by a unique
owned instance with matching nonempty identities:

```nim
var bound = false
…
if observed.ownedByCluster.state != esObserved: continue
if observed.identity.podRef.uid.len == 0: continue
if inst.podUid.len == 0: continue
if observed.identity.podRef.uid != inst.podUid: continue
bound = true
```

A foreign instance, a missing telemetry Pod UID and a missing topology
Pod UID are all rejected.

## The output

The machine readable output is ONE document. The predecessor wrote the
observation document and then a SEPARATE document per diagnostic
assessment, so a consumer could not parse the output as a single JSON
document.

The schema version was bumped to `eaw.observation/v3`, and the
diagnostics now travel INSIDE the envelope:

```json
{ "schema_version": "eaw.observation/v3", "clusters": [], "diagnostics": [],
  "warnings": [], "errors": [] }
```

A diagnostic acquisition failure now PARTICIPATES in the exit code.
