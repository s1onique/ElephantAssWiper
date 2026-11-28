# 07 — Compatibility corrections (W7, closes F12)

The work was kept narrowly scoped to correcting the existing documentation.
No metrics scraper was implemented and no custom monitoring was authorised.

## The corrections

| Topic                          | Correction                                                        |
| ------------------------------ | ------------------------------------------------------------------ |
| Immutability of the sources    | Every upstream source must be named by an immutable release tag or an exact commit. A mutable branch such as `main` is never a verification source. |
| CNPG 1.31 bootstrap            | The concrete representation is documented: the `bootstrap-instance` init container and the `cnpg.io/bootstrapPending` annotation, which is removed on success. |
| Bootstrap completion semantics | The container remains in the Pod specification for the whole Pod lifetime, so its mere presence is never evidence of an active bootstrap. |
| Primary Lease                  | The capability, the identity and the freshness semantics are separated from the administrative fencing. |
| Replica replacement annotation | The patch-level behaviour is retained.                              |
| Divergence fencing             | The operator's divergence **containment** is distinguished from **administrative fencing**. The containment is not a permanent rebuild prohibition. |
| Default slot metrics           | The default replication-slot metrics must be inspected at the relevant release tags before EAW concludes that a custom metric is necessary. |
| `restart_lsn`                  | The slot retention distance, `LSN_current - LSN_restart`.            |
| `safe_wal_size`                | The remaining WAL safety budget, **not** the retained bytes and **not** the number of bytes on disk. |
| Barman Cloud plugin            | The native backup status fields stop being updated after the migration to a plugin-based backup system, so EAW must not read them as current recoverability evidence. |
| Operator version               | The documented, the observed and the qualified versions are now three distinct notions. |

## The quantities EAW must not conflate

```
slot retention distance = LSN_current - LSN_restart
replica replay lag      = LSN_current - LSN_replay
```

These are two different quantities and neither is a byte count. A byte count
requires the WAL segment size and the number of retained segments, and even
then it is an estimate rather than an observation. EAW reports LSN distances
and never a "retained bytes" figure that it cannot observe.

## The compatibility model is version aware

The predecessor model was **version informed**: it carried knowledge
gathered from several CNPG releases. It is now **version aware**:
`src/eaw/domain/compatibility.nim` selects a runtime contract from the
observed operator version.

An unknown or unparsable operator version yields `csUnknown` for every
capability. EAW may then still observe conservatively, but it never claims
that a capability is present and it never claims compatibility.
