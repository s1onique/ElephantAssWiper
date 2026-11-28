# 06 — Negative Controls

A test that cannot fail proves nothing. Each critical protection was
temporarily removed, the qualification was rerun, and the failure was
observed. The production code was then restored and the complete gate was
rerun.

## The five mandated controls

| ID   | Protection                | What was removed                                       | Witness that failed | Result |
| ---- | ------------------------- | ------------------------------------------------------ | ------------------- | ------ |
| NC-1 | Missing evidence handling | The rule that a missing primary identity is unknown    | T03                 | FAILED |
| NC-2 | Ownership verification    | The rule that a foreign Pod yields `UNKNOWN`           | T14                 | FAILED |
| NC-3 | Timeout handling          | The subprocess deadline                                | T19                 | FAILED |
| NC-4 | Mandatory test coverage   | One mandatory witness implementation                   | the ENG-04 gate     | FAILED |
| NC-5 | Source-length gate        | Nothing removed; a 501-line file was presented        | the ENG-03 gate     | FAILED |

## NC-1 — Missing evidence handling

**Protection.** `classifyLifecycle` sets `evidence.missingPrimary` when
`status.currentPrimary` was not observed, or when it was observed empty.
A missing primary yields `clUnknown`.

**Removal.** The assignment was disabled, so a missing primary no longer
influenced the classification.

**Observation.**

```
FAIL  T03  missing primary identity yields UNKNOWN
FAIL  T03  missing primary identity yields an unknown verdict
== 36 witnesses executed, 2 failed ==
```

**Restored.** `src/eaw/domain/lifecycle.nim` was restored byte for byte and
verified with `diff`.

## NC-2 — Ownership verification

**Protection.** `classifyLifecycle` sets `evidence.ownershipConflict` when
a Pod's owner reference does not match the observed Cluster UID, or when the
ownership could not be determined at all.

**Removal.** The ownership check was disabled, so a foreign Pod was
accepted.

**Observation.**

```
FAIL  T14  a foreign pod yields UNKNOWN
== 36 witnesses executed, 1 failed ==
```

Note that the second T14 witness — "a foreign pod makes the evidence
incomplete" — still passed, because the evidence-completeness rule in
`assess` is an independent protection. This is the intended layering: one
control being removed does not silently remove the other.

**Restored.** `src/eaw/domain/lifecycle.nim` was restored byte for byte and
verified with `diff`.

## NC-3 — Timeout handling

**Protection.** `runBounded` computes a deadline from the configured
timeout and terminates and then kills a child that outlives it.

**Removal.** The deadline comparison was removed, so the adapter waited for
the child indefinitely.

**Observation.**

```
FAIL  T19  a subprocess that exceeds the deadline is reported
FAIL  T19  a timed out subprocess is never observed
== 28 witnesses executed, 2 failed ==
```

The removal was also observable in the wall clock: the suite took about 30
seconds instead of about 0.4 seconds, because the `sleep 30` child was
allowed to finish.

**Restored.** `src/eaw/adapters/kubernetes.nim` was restored byte for byte
and verified with `diff`.

## NC-4 — Mandatory test coverage

**Protection.** `tools/gates.nim` requires every one of the thirty
mandatory witness identifiers to be present in the test sources.

**Removal.** The T05 implementation and its identifier were removed from
`tests/unit/main.nim`.

**Observation.**

```
GATES: FAIL
  [ENG-04] mandatory witness T05 is not implemented
```

The gate refused to pass. This is the "a skipped mandatory witness is a
qualification failure, not a successful test" requirement, enforced
mechanically rather than by convention.

**Restored.** The T05 implementation was put back and the gate passes
again.

## NC-5 — Source-length gate

**Protection.** `tools/gates.nim` rejects any handwritten source or test
file with more than 500 physical lines.

**Removal.** Nothing was removed. A deliberately oversized file was
presented, which is the control the ACT specifies.

**Observation.**

```
GATES: FAIL
  [ENG-03] src/eaw/domain/eaw-oversized-probe.nim has 501 lines (limit 500)
```

The gate named the rule, the file and the actual line count.

**Restored.** The probe file was deleted and the gate passes again.

## The permanent form of these controls

The NC-4 and NC-5 controls are not a one-off exercise. They are permanent
witnesses:

* **T27** in `tests/contract/gates_test.nim` presents a 501-line file and
  asserts that the gate rejects it, names the ENG-03 rule and names the
  offending file. It then removes the probe and asserts that the repository
  passes again.
* **T28** in the same file temporarily replaces the content of the unit
  test source, asserts that the gate fails, asserts that the report names
  the ENG-04 rule and a missing witness, and then restores the original
  content byte for byte.

So the gate is not merely trusted: its ability to fail is itself a
qualified behaviour.

## The restoration verification

After all five controls:

```
$ diff /tmp/assessment.nim.bak src/eaw/domain/assessment.nim
$ diff /tmp/lifecycle.nim.bak src/eaw/domain/lifecycle.nim
$ diff /tmp/kubernetes.nim.bak src/eaw/adapters/kubernetes.nim
```

All three comparisons produced no output, which means the three patched
production files are byte for byte identical to their pre-control state.

The probe files were removed, and `find . -name '*probe*'` returned nothing.

The complete qualification gate was then rerun from a clean build. The
result is recorded in `08-exit-report.md`.
