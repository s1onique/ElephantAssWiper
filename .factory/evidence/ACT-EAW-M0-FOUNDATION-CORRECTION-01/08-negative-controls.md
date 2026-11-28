# 08 — Negative controls

Every control executes against an isolated temporary subject. No permanent
test overwrites a tracked source file, and the production repository is
verified to be byte-identical after the controls have run.

## The permanent qualification negative controls

| ID  | Negative control                                      | Result |
| --- | ----------------------------------------------------- | ------ |
| Q01 | A mandatory witness remains in the source but is not invoked | **rejected** |
| Q02 | A mandatory suite is omitted                          | **rejected** |
| Q03 | A mandatory witness is explicitly skipped             | **rejected** |
| Q04 | A witness fails but the enclosing suite returns success | **rejected** |
| Q05 | A malformed execution record                          | **rejected** |
| Q06 | An empty execution receipt                            | **rejected** |
| Q07 | A source file contains 501 physical lines             | **rejected** |
| Q08 | A qualification input changed after the receipt        | **rejected** |
| Q09 | A stale receipt reused for a different source tree     | **rejected** |

## The addendum controls

| ID  | Negative control                                      | Result |
| --- | ----------------------------------------------------- | ------ |
| A01 | A genuine output overflow is distinguished from an ordinary process failure | **rejected** |
| A02 | Invalid subprocess arguments cannot satisfy an overflow witness | **rejected** |
| A03 | Disabling the output bound causes the qualification to fail | **rejected** |
| A04 | A successful empty suite is rejected                  | **rejected** |
| A05 | A failed witness with a suite exit of 0 is rejected   | **rejected** |
| A06 | A missing mandatory witness with a suite exit of 0 is rejected | **rejected** |
| A07 | An unknown witness identity cannot satisfy the coverage | **rejected** |
| A08 | A duplicate execution record cannot inflate the coverage | **rejected** |
| A09 | A false caller-supplied subject identity is rejected  | **rejected** |
| A10 | A stale executable reuse is rejected                  | **rejected** |
| A11 | A subject change during the qualification is detected | **rejected** |
| A12 | A hanging test suite fails within the outer deadline  | **rejected** |
| A13 | An excessive test-suite output is bounded             | **rejected** |
| A14 | Repeated process execution does not leak descriptors  | **rejected** |
| A15 | An unreadable mandatory source causes a gate failure  | **rejected** |
| A16 | A missing mandatory source root causes a gate failure | **rejected** |
| A17 | An altered license content is detected                | **rejected** |
| A18 | A structured witness record survives a JSON round trip | **rejected** |
| A19 | Malformed fencing evidence cannot mean unfenced        | **rejected** |
| A20 | A forced termination of a negative control leaves the source unchanged | **rejected** |

## The isolation guarantee

The predecessor `tests/contract/gates_test.nim` overwrote the real
`tests/unit/main.nim` and created a probe under `src/eaw/domain/`. A
`finally` block does not protect against SIGKILL, a host failure or a
concurrent execution.

The corrected control copies the subject into a temporary directory:

```nim
proc isolatedCopy(): string =
  let source = repoRoot()
  let target = getTempDir() / ("eaw-gate-control-" & $getCurrentProcessId())
  removeDir(target)
  createDir(target)
  for dirName in ["src", "tests", "tools"]:
    copyDir(source / dirName, target / dirName)
  ...
```

and asserts the isolation explicitly:

```nim
harness.check("T28", "the negative controls did not modify the test source",
  readFile(witnessFile) == originalWitness)
harness.check("T28", "the negative controls did not modify the gate source",
  readFile(gatesFile) == originalGates)
```

The `A20` witness repeats the check after a **forcibly terminated** control
process, so the guarantee holds under the failure mode that the `finally`
block could not survive.
