# Contributing to Elephant Ass Wiper

Thank you for helping. EAW is a safety-critical diagnostic tool: an
overconfident report is worse than no report at all.

## The engineering rules

These rules are not negotiable. They are enforced mechanically by
`make lint` where a machine can check them.

| ID     | Rule                                                                     |
| ------ | ------------------------------------------------------------------------ |
| ENG-01 | Nim-first implementation                                                 |
| ENG-02 | No Python, Go, Rust or Node.js runtime dependencies                      |
| ENG-03 | Maximum 500 physical lines per handwritten source or test file           |
| ENG-04 | Unit tests from day zero                                                 |
| ENG-05 | Pure domain logic separated from side effects                            |
| ENG-06 | Explicit representation of missing, unsupported and conflicting evidence |
| ENG-07 | Unknown state must never silently become healthy                         |
| ENG-08 | Deterministic fixture-based qualification                                |
| ENG-09 | No unbounded subprocess execution or network requests                    |
| ENG-10 | No secrets or unsanitized production evidence committed                  |
| ENG-11 | No speculative frameworks or unnecessary abstractions                    |
| ENG-12 | No automatic push or merge                                               |
| ENG-13 | No shell interpolation of externally supplied arguments                  |
| ENG-14 | No production mutations, including server-side dry-run mutations         |

## Getting started

```
make build
make check
```

You need a Nim 2.x toolchain. Nothing else.

## Where to put your code

```
src/eaw/domain/     the pure functional core: no imports, no side effects
src/eaw/adapters/   the impure shell: Kubernetes, CNPG mapping, fixtures
src/eaw/engine/     the orchestration between the adapters and the domain
src/eaw/cli.nim     argument parsing and rendering only
tools/gates.nim     the repository invariant gates
tests/unit/         pure domain tests
tests/integration/  adapter and fixture tests
tests/contract/     CLI and schema contract tests
```

The domain modules must not import an adapter, read a file, query a clock or
touch the network. Timestamps and observations are inputs.

## Writing a test

Every test is a *witness*. A witness has an identifier, a description and an
outcome, and the harness records it so the qualification receipt reports
actual executions rather than a claimed count.

```
harness.checkEqual("T22", "the healthy fixture lifecycle",
  $assessment.lifecycle, "HEALTHY")
```

When you add a scenario, add a fixture under `tests/fixtures/` and a case to
the fixture table in `tests/integration/fixtures_test.nim`.

## Negative controls

A test that cannot fail proves nothing. For every critical protection,
demonstrate that removing the protection makes the witness fail, then restore
the production code and rerun `make check`.

## Before you open a pull request

```
make clean
make build
make check
git diff --check
git status --short
```

No generated binary, build cache or production evidence may be committed.

## Reporting a safety concern

If you find an observation that overstates what EAW knows, that is a safety
bug. Please open an issue describing the observation, the evidence that was
available, and the output EAW produced.
