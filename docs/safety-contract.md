# Future Safety Contract

This document defines the invariants that a future EAW remediation executor
**must** satisfy. No executor exists in M0. Nothing in this repository
implements any of these invariants yet, and no placeholder that bypasses
them is permitted.

The invariants are written for a future CNPG-native remediation backend. They
are deliberately stricter than the operator's own behaviour, because a
remediation tool that is merely as careful as the operator adds no safety.

## The invariants

| ID     | Invariant                                                                |
| ------ | ------------------------------------------------------------------------ |
| INV-01 | Current primary is never a rebuild target                                |
| INV-02 | Designated target primary is never a rebuild target                      |
| INV-03 | Ambiguous role or ownership prohibits action                             |
| INV-04 | Missing evidence prohibits action                                        |
| INV-05 | Incompatible lifecycle transition prohibits action                       |
| INV-06 | Synchronous replication safety is preserved                              |
| INV-07 | Configured minimum redundancy is preserved                               |
| INV-08 | At most one unresolved rebuild per cluster                               |
| INV-09 | Explicit cluster opt-in is mandatory                                     |
| INV-10 | Remediation budget is durable across restarts                            |
| INV-11 | Archive failure alone cannot authorize a replica rebuild                 |
| INV-12 | Unqualified CNPG versions cannot authorize mutations                     |
| INV-13 | EAW does not directly delete PVCs or PVs                                 |
| INV-14 | Every action has stable target identity                                  |
| INV-15 | Ambiguous action outcome prohibits blind retry                           |
| INV-16 | Recoverability requirements must be satisfied                            |
| INV-17 | Unreachable-node storage and fencing risks prohibit unsupported recovery |
| INV-18 | Old observations cannot authorize new mutations                          |

## Notes on the hard ones

### INV-01 and INV-02

The current primary holds the write lease. The designated target primary is
the instance the operator has chosen to promote. Neither may ever be a
rebuild target, because a rebuild destroys the data of the instance that is
serving writes.

CloudNativePG enforces this for `alpha.cnpg.io/unrecoverable`: the annotation
is honoured regardless of the instance state, but it can only be used on
instances that are neither the current primary nor the designated target
primary. EAW must reach the same conclusion **before** it acts, not rely on
the operator to reject the action.

### INV-03 and INV-04

An ambiguous role, an ambiguous ownership relationship, or a missing piece of
evidence prohibits the action. This is the M0 diagnostic principle carried
forward: unknown is not healthy, and unknown is not actionable.

### INV-05

A remediation is prohibited while the cluster is mid-transition. The
transitions that prohibit action include a switchover in progress, a
failover in progress, a rolling update, a scale operation and a bootstrap.
CNPG 1.31 introduces further lifecycle states, and EAW must use the
version-aware classification, not a hardcoded phase list.

### INV-06 and INV-07

The action must preserve the configured synchronous replication safety and
the configured minimum redundancy. Rebuilding the last healthy replica of a
two-instance cluster would break both.

### INV-11

An archive failure alone cannot authorize a replica rebuild. A failing WAL
archiver is a separate incident with a separate remedy. Rebuilding a replica
because the archive is broken destroys the very evidence that the archive
failure would be investigated with.

### INV-12

A CNPG version that EAW has not qualified cannot authorize a mutation. The
compatibility matrix in `docs/cnpg-compatibility.md` records which versions
EAW has verified and against which upstream sources.

### INV-13

EAW never deletes a PersistentVolumeClaim or a PersistentVolume directly. It
requests the operator's own supported replacement mechanism, so that the
operator's fencing, lease handling and timeline reconciliation apply.

### INV-15

When the outcome of an action is ambiguous, a blind retry is prohibited. The
action must be re-observed first, because a retry against an already
replaced instance can destroy the replacement.

### INV-17

When a node is unreachable, the storage detach behaviour and the fencing
risk are unknown. CloudNativePG's own documentation warns that force
removing a Pod on an unreachable node does not stop any process that might
still be running there, and whether the underlying volumes are detached
depends on the storage driver. A recovery that assumes a clean detach is not
qualified.

### INV-18

An observation that is no longer current cannot authorize a new mutation.
Every action must be based on a fresh observation of the current state, not
on a cached or earlier reading.

## A note on atomicity

A conditional Pod patch cannot atomically fence changes to a separate CNPG
Cluster resource. A patch that checks the Pod's labels and mutates the
Cluster in one call has no transactional guarantee across the two objects.
Any future implementation must therefore establish the ordering itself, or
decline to act when the ordering cannot be established.

Future qualification must establish the actual operator-side guarantees
under competing failover, switchover and reconciliation operations. Until
that qualification exists, no mutation is permitted.

## The realistic limits of the POSIX cleanup

The bounded process runner terminates the process GROUP that it created.
That is the strongest guarantee POSIX offers to a parent that did not
create the child itself, and it has honest limits that EAW documents rather
than hides.

| Situation                                        | What happens                                                            |
| ------------------------------------------------ | ----------------------------------------------------------------------- |
| A descendant of the owned group                   | The group signal reaches it. It is terminated with the group.          |
| A descendant that ESCAPED the group voluntarily   | It survives. The group signal never reaches it. The runner reports `descendantsSurvived`, and the invocation is never reported as a successful completion. |
| A child that ignores SIGTERM                      | The group is signalled with SIGKILL after a bounded grace.              |
| A child that cannot be reaped immediately          | The reaping is bounded. The failure is reported; the child is never waited for indefinitely. |
| A process that is unkillable                       | It survives. The cleanup reports the failure.                           |
| A `fcntl`, `poll`, `read` or `waitpid` failure     | The failure is handled explicitly. It is never silently ignored, and it never produces an empty successful reading. |

The rule that follows from this table: **an invocation is complete only
when the direct child was reaped AND both pipes reached end of file.** The
exit of the direct child alone never implies the completion of the
invocation, and a completed invocation never implies that every descendant
is gone.

## The no-shell contract

The runner executes its child with `execv`, never with `execvp` and never
through a shell. `execvp` invokes a shell when the executable has an
unrecognised format (ENOEXEC), which would contradict the unconditional
no-shell contract. Because `execv` does not search the PATH, the executable
is resolved to an absolute path BEFORE the fork.

The argument vector is allocated in C memory. A `cstring` is a raw pointer:
it does not keep the Nim string alive, so a garbage collection between the
construction of the vector and the `exec` could free the argument data.
C-allocated memory cannot be collected.

## The deadline is a bound on the whole invocation

The deadline of the runner bounds the whole invocation, not only the wait
for the direct child. The termination grace and the drain grace are
bounded and are measured in MILLISECONDS.
