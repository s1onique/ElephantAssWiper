# 04 — The diagnostic semantics

`src/eaw/domain/telemetry_assessment.nim` is the pure assessment. It is a
deterministic function of the M0 topology observations and the M1
PostgreSQL telemetry. It reads no clock and consults no adapter.

## The independent dimensions

The eight required dimensions are kept SEPARATE. They are never collapsed
into one generic lag field.

| Dimension | The domain field |
| --------- | ---------------- |
| The receive lag | `InstanceTelemetry.receiveLag` |
| The flush lag | `InstanceTelemetry.flushLag` |
| The replay lag | `InstanceTelemetry.replayLag` and `replayLagBytes` |
| The slot retention distance | `SlotTelemetry.retentionDistance` |
| The WAL occupancy | `InstanceTelemetry.walOccupancy` |
| The archive backlog | `InstanceTelemetry.pendingArchiveCount` |
| The archive progress | `InstanceTelemetry.archivedCount`, `failedArchiveCount`, `secondsSinceLastArchive` |
| The recoverability | `InstanceTelemetry.firstRecoverabilityPoint`, `lastAvailableBackup` |

Every quantity carries its own evidence state and its own provenance. A
byte quantity is a 64-bit unsigned integer.

## The findings

| Finding | The required evidence |
| ------- | --------------------- |
| `REPLICA_LAG_OBSERVED` | A valid replica lag observation above the threshold |
| `REPLICATION_DISCONNECTED` | The WAL receiver of an instance that is in recovery is not running |
| `SLOT_RETENTION_OBSERVED` | A valid physical slot retention distance above zero |
| `INACTIVE_SLOT_RETAINING_WAL` | An inactive physical slot with a positive retention distance |
| `ARCHIVE_BACKLOG_OBSERVED` | A positive pending archive count |
| `ARCHIVE_FAILURE_OBSERVED` | A valid archival failure count |
| `WAL_STORAGE_PRESSURE` | The observed occupancy against the configured policy |
| `MULTIPLE_RETENTION_CAUSES` | Independent evidence of more than one condition |
| `TELEMETRY_INCOMPLETE` | A required observation is unavailable or unsupported |
| `TELEMETRY_IDENTITY_CONFLICT` | The observations cannot be bound to the instance |

The findings COEXIST. A cluster with a lagging replica AND a failing
archiver reports both.

## What the assessment never does

| Never | Why |
| ----- | --- |
| Claims a causal attribution | The presence of a lagging replica and an archive failure does not establish that one caused the other. |
| Attributes a logical slot to a replica | A logical slot belongs to a subscriber, not to a standby. |
| Reports a persistent staleness | One observation establishes a lag, never a permanent staleness. That diagnosis belongs to M2. |
| Names a destructive action | EAW observes. It does not act. There is no executor. |
| Collapses a missing metric into a zero | Unknown is not healthy. |

The witnesses M124, M138 and M140 qualify those limits against the
PRODUCTION assessment.

## The thresholds

The thresholds are explicit, configurable and carry a documented unit.

| Threshold | The default | The unit |
| ---------- | ----------- | ------- |
| `replayLagSeconds` | 60 | seconds |
| `flushLagSeconds` | 60 | seconds |
| `slotRetentionBytes` | 1073741824 | bytes |
| `walOccupancyFraction` | 0.8 | a fraction of the observed capacity |

There is NO universal replica-lag threshold that automatically equates lag
with staleness. The defaults are an EXAMPLE of a documented policy, and a
deployment configures its own.

A threshold exceedance is a DISTINCT fact from an observed underlying
failure. Exceeding the replay lag threshold produces
`REPLICA_LAG_OBSERVED`, and it never produces a finding that claims the
replica is broken.

## The archive backend authority

The backend is determined from the OBSERVED Cluster configuration, never
from the metrics.

| Classification | Meaning |
| -------------- | ------- |
| `ARCHIVE_DISABLED` | No archive configuration |
| `NATIVE_BARMAN` | The in-core Barman Cloud backend |
| `BARMAN_CLOUD_PLUGIN` | The Barman Cloud CNPG-I plugin |
| `OTHER_PLUGIN` | Another archive plugin |
| `CONFLICTING_CONFIGURATION` | More than one archive backend is configured |
| `UNKNOWN` | The configuration could not be read |

The native backend and the plugin expose DIFFERENT backup metrics, and
neither of them establishes current WAL archival progress. The witnesses
M135 and M136 qualify the separation.

## The M1 limitation

A single observation can establish that a replica is LAGGING. It
generally cannot establish that the replica is permanently stale, unable to
recover or safe to destroy.

The persistent temporal diagnosis belongs to M2, which observes the same
dimensions over time. For the same reason, a single counter sample never
establishes archive health: `archived_count` and `failed_count` are
counters, so only the change between two observations carries information.

## The identity binding

An observation is bound to an instance by the Pod UID and by the Cluster
UID. A telemetry collection of another Cluster is an identity conflict, and
an observation whose Pod UID does not match the observed Pod is an identity
conflict. Neither is ever consumed as an observation.

The witnesses M133 and M134 qualify both cases.

## The exit codes and the schema

The machine-readable output remains deterministic. The observation schema
carries its own `schema_version`, and the telemetry extension adds a
SEPARATE document rather than changing the observation schema. The
existing observation schema is therefore NOT broken, and the schema
version is NOT bumped by this ACT.

The `eaw inspect` command gained the `--telemetry` option. The option is
optional: without it, the assessment reports the PostgreSQL dimensions as
unknown, exactly as the predecessor did.
