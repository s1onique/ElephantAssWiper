# 04 — Architecture Decisions

Each decision records the alternatives that were considered, the choice, and
the reason.

## ADR-01 — Nim as the implementation language

**Decision.** Nim, with no external Nim dependencies.

**Alternatives.** Go, Rust, Python, Node.js.

**Reason.** ENG-01 and ENG-02 are non-negotiable. Nim was additionally
chosen because it compiles to a single static native executable, which makes
the CI qualification a plain Linux AMD64 build with no runtime to install.
The standard library covers everything EAW needs: process execution,
JSON, tables, options, streams and file system access.

**Consequence.** The entire implementation is the standard library. There is
no dependency to justify, pin or license-review.

## ADR-02 — A pure functional core with an imperative shell

**Decision.** `src/eaw/domain/` is pure. It does not import an adapter,
read a file, query a clock or touch the network. The adapters and the CLI
are the imperative shell.

**Alternatives.** A single module with the Kubernetes client inline; a
layered architecture with a service interface between the domain and the
adapters.

**Reason.** ENG-05 requires the separation, and the ACT requires that the
policy engine be testable without Kubernetes, PostgreSQL, S3 or the
network. A separate service interface would have been a speculative
abstraction (ENG-11) with one implementation.

**Consequence.** The same input always produces the same assessment, and
the fixtures and the live adapter exercise the identical production
assessment path. The domain is verified by inspection and by the
architecture gate.

## ADR-03 — A bounded `kubectl` subprocess adapter

**Decision.** The Kubernetes adapter shells out to `kubectl` with an
argument vector, a deadline, a bounded output capture and child cleanup.

**Alternatives.** A full Kubernetes client in Nim; a direct HTTPS client
against the API server; a persistent sidecar.

**Reason.** The ACT explicitly prefers a bounded `kubectl` adapter for M0
as a deliberate bootstrap decision. A `kubectl` adapter needs no client
library, no kubeconfig parsing, no TLS stack and no credential handling —
it inherits the operator's own authentication. That removes an entire
class of security surface from a tool that is meant to be safe.

**Consequence.** The adapter depends on `kubectl` being installed and on
the caller's kubeconfig. The dependency is explicit and documented, and it
is the first thing to replace when the diagnostics mature.

**The request timeout is not a subprocess bound.** `--request-timeout`
bounds the API server request, not the lifetime of the child process. The
adapter therefore enforces its own deadline, terminates the child, kills it
if it refuses to exit, and drains the output on a dedicated thread so that
a chatty child can never block the parent.

## ADR-04 — Explicit evidence states

**Decision.** Every observable fact carries one of `esObserved`,
`esMissing`, `esUnsupported`, `esUnavailable` or `esConflicting`.

**Alternatives.** A nullable value with an `Option`. A boolean
`available` flag alongside the value. A single "unknown" sentinel.

**Reason.** ENG-06 requires the explicit representation of missing,
unsupported and conflicting evidence, and ENG-07 requires that unknown
never silently becomes healthy. A nullable value collapses *absent*,
*unsupported* and *could not be collected* into one state, and the
distinction is operationally meaningful: a missing PVC is a fact about the
cluster, an unavailable PVC collection is a fact about the observer.

**Consequence.** The domain code is more verbose. The output is more
honest. A single `Option` would have been simpler and would have lost the
information that the ACT requires.

## ADR-05 — Current primary and target primary are tracked separately

**Decision.** `InstanceRole` has distinct `irPrimary` and `irTargetPrimary`
values, and `currentPrimary` and `targetPrimary` are separate observations.

**Alternatives.** A single `isPrimary` flag; forcing the target primary
into the primary role during a switchover.

**Reason.** The ACT explicitly requires that the current-primary and
target-primary membership not be lost. During a switchover the two differ,
and collapsing them would hide exactly the transition EAW most needs to
report.

**Consequence.** The `roleOf` derivation returns `irTargetPrimary` for the
designated primary even while another instance is still the current primary.
The fixture `tests/fixtures/transitioning` exercises this.

## ADR-06 — The topology, replication and archive health are separate

**Decision.** Three independent health readings, plus an overall verdict and
an evidence-completeness flag.

**Alternatives.** A single "status" field.

**Reason.** The ACT requires that the output never exaggerates the extent
of the observed evidence, and gives the exact shape of the expected output.
A Kubernetes topology can be perfectly healthy while the PostgreSQL
replication is unknown. Collapsing the three into one status would either
exaggerate the health or hide the gap.

**Consequence.** The verdict for a healthy topology without PostgreSQL
telemetry is `investigation_required`, never `healthy`. The witness T25
enforces this.

## ADR-07 — An unrecognised operator phase is unknown, not healthy

**Decision.** The phase classification is a closed table read from the
upstream `api/v1/cluster_types.go`. A phase outside the table yields
`clUnknown`.

**Alternatives.** Treating an unrecognised phase as healthy, or as
degraded.

**Reason.** ENG-07. A future CNPG release may introduce a phase whose
semantics EAW does not understand. Treating it as healthy would report a
healthy cluster on the strength of an unread state. Treating it as degraded
would report a fault that may not exist.

**Consequence.** EAW may report `UNKNOWN` for a perfectly healthy cluster
running a newer operator. That is the correct behaviour: the observation
was not understood.

## ADR-08 — The bootstrap is detected from two independent signals

**Decision.** A bootstrap is detected from an active bootstrap **Job**
(up to CNPG 1.30) **or** from a bootstrap **init container** (CNPG 1.31+).

**Alternatives.** Detecting the Job only; detecting the init container
only.

**Reason.** R3. CNPG 1.31.0-rc1 replaces the bootstrap Jobs with init
containers. The absence of a Job is therefore not evidence that no
bootstrap is occurring. Supporting only one signal would produce a wrong
answer on one half of the version range.

**Consequence.** Two fixtures, `bootstrapping-job` and `bootstrapping-init`,
exercise the two paths separately.

## ADR-09 — Divergence is observed, never detected

**Decision.** EAW reads `status.divergedInstances` and reports it. EAW
does not implement its own divergence detection.

**Alternatives.** Implementing EAW's own timeline comparison.

**Reason.** R2. CNPG 1.31.0-rc1 already detects divergence, fences the
instance, drops its replication slot, excludes the instance from the read
services, the election and the failover quorum, and reports it through the
`ReplicasHealthy` condition and a metric. Duplicating that would be both
wasteful and less correct.

**Consequence.** EAW reports a diverged instance as a degraded replication
status and as a distinct instance role. A future remediation must not
rebuild a diverged instance while the operator's fencing is in place.

## ADR-10 — The verification gate is written in Nim

**Decision.** `tools/gates.nim` implements the source-length limit, the
mandatory-witness check, the forbidden-runtime check and the license check.

**Alternatives.** A shell script; a CI-only linter.

**Reason.** The ACT asks for a small Nim-based gate implementation and
explicitly rejects a large shell-based CI framework. Writing it in Nim
also keeps ENG-02 satisfied by construction and makes the gate executable
and testable on any platform with the toolchain.

**Consequence.** The gate is itself tested. `tests/contract/gates_test.nim`
presents a deliberately oversized file and a deliberately missing witness
and asserts that the gate rejects both.

## ADR-11 — The adapter never builds a shell command line

**Decision.** The subprocess is launched from an argv vector. The `kubectl`
request timeout flag is assembled by the adapter itself and added to the
vector.

**Alternatives.** `poEvalCommand`, which invokes the system shell.

**Reason.** ENG-13. `poEvalCommand` would require the caller to quote every
externally supplied value, and a quoting mistake is a shell injection. An
argv vector removes the class of bug entirely.

**Consequence.** A value such as `$(touch /tmp/pwned)` reaches the child as
a literal argument. Witness T21 asserts this.

## ADR-12 — A missing primary identity is unknown, not degraded

**Decision.** A missing or unavailable `status.currentPrimary` yields
`clUnknown` and an incomplete evidence flag.

**Alternatives.** Inferring the primary from the instance role labels, or
treating a missing primary as a degradation.

**Reason.** The ACT requires that a missing primary identity be
`UNKNOWN`. Inferring the primary from the labels would make the role
labels, which the operator sets and clears during a transition, the
authoritative source, which they are not.

**Consequence.** The topology health of a cluster without a known primary is
`unknown`, not `degraded`. The absence of evidence is not evidence of a
fault.

## ADR-13 — The output schema is versioned

**Decision.** The JSON output carries `schema_version`, currently
`eaw.observation/v1`.

**Alternatives.** An unversioned document.

**Reason.** The ACT requires a schema version. A diagnostic tool whose
output is consumed by something else needs a way to detect a breaking
change.

**Consequence.** The contract tests assert the version and the presence of
the required fields, and assert that the output is byte-for-byte stable
across runs.

## ADR-14 — No persistence, no service, no executor

**Decision.** M0 contains no database, no long-running reconciliation
service, no mutation backend and no executor of any kind.

**Alternatives.** A SQLite journal; a daemon mode; a placeholder executor.

**Reason.** The ACT requires an incremental architecture and explicitly
forbids a placeholder executor that bypasses the invariants. A persistence
layer before the observation and lifecycle semantics are proven would
freeze an unproven model into a durable format.

**Consequence.** The safety invariants in `docs/safety-contract.md` are
documentation, not code. The epic board records EAW-04, EAW-05 and EAW-06
as `PLANNED`.
