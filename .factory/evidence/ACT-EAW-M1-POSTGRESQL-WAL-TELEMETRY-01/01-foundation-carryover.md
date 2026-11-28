# 01 — The foundation carry-over

This document records the reproduction and the closure of the findings that
the independent review of the predecessor raised. Every closure was
verified by EXECUTION, and every closure was verified to be NON-VACUOUS: the
production rule was reverted, the witness was observed to fail, and the
rule was restored.

## B01 — The launch-error channel was closed before it was read

**Severity:** P1. **Status:** CLOSED.

### The reproduction

The predecessor read the launch status from a descriptor that
`closeIfOpen` had already invalidated:

```nim
closeIfOpen(statusPipe[0])
# The launch status is read before the pipe is closed.
let launchCode = readLaunchStatus(statusPipe[1])
```

The comment contradicted the code. The parent also retained the write end
of the status pipe, so the reader could never observe the end of file that
a successful `exec` produces.

The consequence was that the runner fell back to the ambiguous heuristic

```nim
elif exitCode == 127 and stdout.len == 0 and stderr.len == 0:
  res.outcome = poLaunchFailed
```

so the launch-error channel could never establish a launch failure, and a
valid command that exits with 127 was misreported.

### The closure

The launch status is now read BEFORE the pipe is closed. The parent's
write end is closed promptly after the spawn, so that the reader observes
the end of file. The child reports every setup failure through the status
pipe, including a `chdir` that fails before the `exec`. The ambiguous
fallback heuristic is GONE.

### The execution evidence

```
exit 127   -> outcome=poCompleted   code=127
missing    -> outcome=poLaunchFailed code=127
bad format -> outcome=poLaunchFailed code=127
no dir     -> outcome=poLaunchFailed code=126
```

### The non-vacuity

With the defect reintroduced — the read moved back after the close — the
witnesses M102, M103, M104 and P09 all failed. The witnesses exercise the
launch-error channel itself, and not the fallback heuristic.

## B02 — The supervisor did not supervise the runner under test

**Severity:** P1. **Status:** CLOSED.

### The reproduction

The predecessor suite ran the measured command twice: once directly, and
once under the supervisor. The measured execution was therefore NEVER
supervised. A supervisor timeout was turned into a synthetic, successful
`ProcessResult`:

```nim
if supervisorOutcome == "deadline-exceeded":
  result.outcome = poDeadlineExceeded
  result.deadlineExpired = true
  result.cleanupCompleted = true
  return result
```

A test that intended to qualify the runner could receive a fabricated
successful timeout-handling result.

### The closure

A dedicated scenario process, `tests/support/runner_probe.nim`, now invokes
the PRODUCTION runner and serialises its real result as JSON. The
independent supervisor launches THAT process, so the supervisor owns the
lifetime of the process that runs the runner. The witness reads the real
result of the runner, never a synthetic one.

A supervisor timeout is a QUALIFICATION FAILURE. It is reported as a
launch failure of the scenario, and it is never turned into a successful
result.

The scenario process uses its OWN report flag, `--result`. The
supervisor reserves `--report` for itself and strips that flag from the
command it launches, so a shared flag would never have reached the
scenario process.

## B03 — The forked child left through the runtime shutdown

**Severity:** P1. **Status:** PARTIALLY CLOSED.

### The closure


## B04 — The Git subject fell back to a weaker identity

**Severity:** P1. **Status:** CLOSED.

### The reproduction

The predecessor fell back to a filesystem walk whenever the Git manifest
could not be acquired:

```nim
let (entries, ok) = gitManifest(root)
if ok and entries.len > 0:
  result.entries = entries
else:
  result.entries = walkSubject(root)
```

The fallback applied not only to an exported source tree, but also when Git
was unavailable, when the Git command failed, when a tracked file was
missing and when the manifest acquisition produced no entries. A deleted
tracked fixture therefore produced a SMALLER subject, and the qualification
continued.

### The closure

The subject authority is now explicit and never silently downgraded:

| Environment | Behaviour |
| ----------- | --------- |
| A Git checkout | The Git manifest, or a qualification failure |
| The Git command fails | A qualification failure |
| A tracked file is missing | A qualification failure |
| An unmerged index | A qualification failure |
| An exported source without Git | The explicit, separate, non-Git mode |

The subject manifest carries the authority, and the receipt records it.
The Git listing is NUL delimited, so a path that contains a newline is
represented faithfully.

### The execution evidence

The receipt of the exit head reports:

```
status: passed | authority: git
```

### The non-vacuity

With the silent downgrade restored, M108 and M109 failed, and M110 — the
legitimate non-Git mode — continued to pass. The witnesses therefore
discriminate the three cases.

## B05 — The Lease freshness was recorded but not evaluated

**Severity:** P1. **Status:** CLOSED.

### The reproduction

The predecessor recorded `renewTime` and `leaseDurationSeconds` and never
evaluated them. An expired Lease was indistinguishable from a fresh one.
The predecessor also accepted a single Lease with the wrong name without
producing a conflict.

### The closure

The freshness is now EVALUATED against the observation time, which is an
INPUT: the domain never reads a clock. `src/eaw/domain/lease.nim` holds
the pure evaluation, and the outcome distinguishes a fresh Lease, an
expired Lease, a malformed Lease and an undetermined one. An undetermined
freshness is never reported as fresh.

The name of the Lease is enforced. Since CNPG 1.30 the primary election
uses a Lease named after the Cluster, so a Lease with another name is not
the primary Lease of that Cluster, even when it is the only candidate.

The upstream contract was verified against the CNPG documentation and the
release notes, not inferred.

### The execution evidence

The witnesses M111, M112 and M113 pass. M111 proves that an expired Lease
is detected, that a fresh Lease is detected and that the two are
distinguishable at the same observation time.

## B06 — The topology health ignored the lifecycle facts

**Severity:** P1. **Status:** CLOSED.

### The reproduction

The predecessor `topologyHealth` reached `hsHealthy` from the operator's
healthy phase, the observed ownership, the readiness and the instance
count alone. A fully Ready three instance topology with a conflicting
primary Lease therefore reported a HEALTHY topology while the lifecycle
reported UNKNOWN.

### The closure

The topology health now CONSUMES the lifecycle facts. A contradictory
primary identity, a conflicting primary Lease, an expired Lease, a
wrongly named Lease and an unknown lifecycle can never yield a healthy
topology.

The two dimensions therefore never contradict each other.

### The execution evidence

The fixture expectations changed with the rule. The `conflicting-role` and
the `duplicate-pod-name` fixtures used to expect a healthy or a degraded
topology beside an UNKNOWN lifecycle; they now expect an unknown topology
beside an UNKNOWN lifecycle.

## B07 — Some witnesses claimed more than they demonstrated

**Severity:** P2. **Status:** ADDRESSED WHERE THE MECHANISM WAS TOUCHED.

The ACT did not add twenty new witness identifiers. It repaired the
existing witnesses where their mechanism was touched:

| Witness | Repair |
| ------- | ------ |
| A10 | The stale executable witness now proves that the executable identity is bound to the subject, not that two hashes differ. |
| A03 | The output bound witness now executes the production bound and the production validator. |
| A09 | The false subject witness now exercises the production comparison of the receipt generator. |
| A11 | The subject change witness now exercises the production recomputation. |
| A22 | The checkout independence witness now uses two distinct directories that cannot collide. |
| A24 | The malformed witness witness now rejects an invalid schema and a failed assertion separately. |
| A25 | The wrong suite witness now compares the executing suite with the registered suite. |

The `tools/receipt.nim` regression, in which the explicit comparison
between the executing suite and the record was removed, is restored by the
production validator, which the receipt generator now calls.

## B08 — The historical receipt preservation was incomplete

**Severity:** P2. **Status:** ADDRESSED.

The ordinary qualification output goes into the ignored `build/evidence/`
directory. This ACT publishes its own evidence under
`.factory/evidence/ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01/`, and the
Amendment A under its own `amendment-a-ci/` subdirectory. The predecessor
receipt in the M0 directory is never overwritten. The witness CI06 proves
that an ordinary run leaves the committed historical receipt byte
identical.

The forked child now leaves through `posix.exitnow`, which the Nim
standard library binds to the POSIX `_exit`. The Nim runtime shutdown is
not async-signal-safe, and it flushes buffered output.

### The limits that remain

The following residual items are NOT closed, and the ACT does not claim
that they are:

| Item | Why it remains |
| ---- | -------------- |
| The argument vector is allocated in Nim memory after the fork | The allocation is still a runtime allocation in a potentially multithreaded fork child. The C-allocated array is safe, but the `newSeq[string]` that precedes it is not. |
| The parent `setpgid` success is the only group-ownership proof | A successful child-side setup may still race with a parent-side failure. |
| The direct child is reaped before the group signalling | A process identity reuse remains possible in the window. |
| `stdoutClosed` is calculated after a forced descriptor closure | A forced closure is still indistinguishable from an observed end of file. |
| `countGroupMembers` uses `kill(-pgid, 0)` | A descendant that escaped the group is NOT reliably detectable. |

The runner therefore does NOT claim that escaped descendants are detected.
The predecessor report made that claim; this ACT does not repeat it. The
contract is narrowed to what POSIX actually allows EAW to establish, as the
review required.
