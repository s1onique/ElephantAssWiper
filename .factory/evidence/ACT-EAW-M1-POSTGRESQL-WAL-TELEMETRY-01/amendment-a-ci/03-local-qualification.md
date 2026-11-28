# 03 — The local qualification

The workflow is validated locally before any remote run is attempted. The
local qualification IS the authoritative one: the workflow executes the
same `make check` that the local developers execute.

## The local run of the exit head

```
$ make check
...
GATES: PASS
  source-length limit: 500 lines
  mandatory witnesses:  190
...
== 142 witnesses executed, 0 failed ==     (unit)
== 180 witnesses executed, 0 failed ==     (integration)
== 90 witnesses executed, 0 failed ==      (contract)
== 48 witnesses executed, 0 failed ==      (process)
== 72 witnesses executed, 0 failed ==      (telemetry)
== 81 witnesses executed, 0 failed ==      (qualification)
...
subject: 1dbc997b69189c02a1d415c1680ed86c76538607b950fd51fffb0ac110609b1b
witnesses executed: 613 (150 distinct)
QUALIFICATION: PASS
```

## The workflow validation

The workflow file was validated mechanically:

| Check | The result |
| ----- | --------- |
| The YAML parses | Yes |
| The name | `EAW CI` |
| The triggers | `push`, `pull_request`, `workflow_dispatch` |
| The jobs | `qualify`, `ci-gate` |
| The matrix platforms | `linux-amd64`, `darwin-arm64` |
| The steps of the qualification job | 12 |
| The gate needs | `qualify`, with `if: ${{ always() }}` |
| Every action is pinned to a commit SHA | Yes |
| Every embedded shell script parses | Yes, 0 failures |

The shell scripts were extracted from the parsed workflow and checked with
`bash -n`. A syntax error in a step would fail the CI, and the check
catches it before the run.

## The CI gate entry point

The gate rules live in `src/eaw/qualification/ci_gate.nim`, which the
workflow reaches through `tools/ci_gate.nim`. The negative controls in
`tests/qualification/ci_controls.nim` qualify the SAME module. There is
therefore exactly ONE implementation of the gate rules.

The gate was executed locally against the real receipt:

```
$ ./bin/ci_gate --receipt build/evidence/receipt.json --os Darwin --arch arm64
CI GATE: PASS
  mandatory obligations: 190
  assertions: 613

$ ./bin/ci_gate --receipt build/evidence/receipt.json --os Darwin --arch x86_64
CI GATE: FAIL
  - the architecture of the run is not the expected one

$ ./bin/ci_gate --receipt build/evidence/receipt.json --os Linux --arch arm64
CI GATE: FAIL
  - the operating system of the run is not the expected one

$ ./bin/ci_gate --receipt build/evidence/receipt.json --os Darwin --arch arm64 \
    --subject 0000000000000000000000000000000000000000000000000000000000000000
CI GATE: FAIL
  - the receipt belongs to a different source subject
```

The gate therefore discriminates: a correct run passes, and a wrong
platform, a wrong operating system and a foreign receipt all fail.

## The failure semantics

| Condition | The CI result |
| --------- | ------------ |
| A compilation failure | FAIL |
| A missing mandatory witness | FAIL |
| A skipped mandatory witness | FAIL |
| A failed assertion | FAIL |
| An invalid execution record | FAIL |
| A subprocess deadline exceeded | FAIL |
| The subject changed during the qualification | FAIL |
| An executable identity changed | FAIL |
| A missing qualification receipt | FAIL |
| A receipt that reports an incomplete qualification | FAIL |
| A platform mismatch | FAIL |
| A successful complete qualification | PASS |

No mandatory qualification step uses `continue-on-error`. The gate
requires the result to be exactly `success`, so a cancelled and a skipped
mandatory job are both a failure.
