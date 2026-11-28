# 02 — The metrics contract

The complete contract is in `docs/metrics-contract.md`. This document
records how it was established and what it established.

## The upstream sources

Every metric was read from an IMMUTABLE upstream source. A mutable branch
was never used, because its content can change after the fact.

| Source | Reference |
| ------ | --------- |
| The default monitoring queries | `cloudnative-pg/cloudnative-pg` tag `v1.30.2`, `config/manager/default-monitoring.yaml` |
| The default monitoring documentation | `cloudnative-pg/cloudnative-pg` tag `v1.30.2`, `docs/src/monitoring.md` |

The compatibility matrix of the repository lives in
`docs/cnpg-compatibility.md`. The metric contract is bound to the operator
versions that the matrix qualifies.

## What the exporter actually exposes

The default monitoring set of the verified release defines the following
SQL queries, and the operator computes the following metrics in Go:

| Query | The metrics it produces |
| ----- | ---------------------- |
| `pg_replication` | the lag, the recovery role, the WAL receiver state and the number of streaming replicas |
| `pg_replication_slots` | the slot name, the slot type, the database, the activity and the restart-LSN distance |
| `pg_stat_archiver` | the archived count, the failed count, the seconds since the last archival and the last archival times |
| `pg_stat_replication` | the sent, the write, the flush and the replay distances and the corresponding lag seconds |
| `pg_wal` (operator computed) | the WAL segment count, the WAL size and the volume size |
| `pg_wal_archive_status` (operator computed) | the number of `.ready` and `.done` files |

The replication slot information IS exposed by the default set. That was
verified against the upstream query, not inferred from a metric name.

## The two facts that the operator computes

`cnpg_collector_pg_wal` and `cnpg_collector_pg_wal_archive_status` do NOT
appear in the SQL ConfigMap. They are computed by the operator in Go, from
the file system of the WAL directory. The distinction matters: the WAL
occupancy is a PHYSICAL measurement, while the slot distance is a LOGICAL
one. The two never agree, and EAW keeps them apart.

## The support levels

The required observation inventory is in the contract document. The
consequence that matters is:

| Observation | Support level |
| ----------- | ------------- |
| The recovery MODE, streaming or archive-based | `SUPPORTED_BUT_NOT_EXPOSED` |

The default exporter exposes the recovery ROLE, never the recovery MODE.
EAW therefore never infers the mode from the presence of a WAL receiver: a
standby that is still restoring an archive also runs a WAL receiver once it
reaches the consistency point.

Every other required observation is `SUPPORTED_AND_OBSERVABLE`, with the
exception of the plugin-based recoverability, which is
`VERSION_DEPENDENT` because the plugin metrics are not part of the default
monitoring set.

## The precision limitation

`pg_wal_lsn_diff` returns `numeric` in PostgreSQL, and the exporter
converts it to a Prometheus float64 sample. A float64 carries 53 bits of
mantissa, so an exact 64-bit LSN difference is not representable beyond
2^53 bytes.

EAW therefore treats the slot distance as an APPROXIMATE byte quantity.
It never fabricates an exact 64-bit LSN from a rounded sample, and the byte
quantities are carried in a 64-bit unsigned integer, never in a 32-bit
one.

## The deprecated metrics

The three backup metrics are deprecated since CNPG 1.26. They are still
consumed, because they are the only recoverability evidence that the
default set exposes, but they are read with their deprecation in mind:
a value of zero means that no backup completed to the object store YET,
and it is not a failure.

The upstream documentation states that these metrics "will remain zero
until the first backup is completed to the object store. This is separate
from WAL archiving." The separation is honoured in the domain: a successful
base backup never establishes that WAL archiving succeeded. The witness
M136 proves it.
