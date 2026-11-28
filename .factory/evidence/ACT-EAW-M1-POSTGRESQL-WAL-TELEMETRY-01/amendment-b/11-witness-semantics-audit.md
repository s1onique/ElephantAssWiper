# 11 — The witness semantics audit

The Addendum requires that a witness establishes the property its
obligation claims, and that it exercises a PRODUCTION decision rather
than an auxiliary function.

## The corrected witnesses

| Witness | Entry behaviour | Correction |
| ------- | --------------- | ---------- |
| M106 | the result of a normal exit-127 invocation | the outer supervisor is actually expired while the runner scenario executes |
| M107 | a normally completed invocation | the observed EOF and the forced closure are exercised separately |
| M109 | a directory that was not a Git repository | a REAL Git repository, a tracked file, a DELETION of that file, and the qualification that fails closed |
| M124 | the logical retention is not reported | the logical slot retention is PRESERVED without attributing it to a CNPG standby |
| M127 | the existing lagging replica fixture | TWO genuinely distinct retention mechanisms are exercised |
| M131 | a connection refusal and a post-download size rejection | the timeout, the slow trickle and the oversized STREAMING case |
| M132 | the first match was ACCEPTED | the conflict is REQUIRED and never resolved to a first match |
| M133 | a static topology object was changed | the Pod UID changes BETWEEN the pre-scrape and the post-scrape observation |
| M134 | the Cluster UID was changed | the primary identity changes while the Cluster UID is preserved |
| M135 | manually assigned enum values | the native metrics are fed into a PLUGIN configured production assessment |
| M136 | the collector fields | the FINAL archive assessment is verified without archival evidence |
| M139 | four extracted values | the normalised fixture and HTTP outputs are compared, INCLUDING the evidence states |
| CI02 | artificial counters to the evaluator | the actual qualification coverage decision is invoked |
| CI03 | selected artificial summary fields | the malformed and the incomplete documents are fed into the PRODUCTION gate |
| CI04 | an operating system mismatch | the actual aggregate receipt reconciliation is exercised |
| CI06 | a receipt hashed around a manifest calculation | an ordinary qualification runs, and the historical evidence is verified before and after |

## The added witnesses

| Witness | Obligation |
| ------- | ---------- |
| M141 | the upstream metric names are recognised |
| M142 | the upstream WAL example yields a correct ratio |
| M143 | an empty telemetry collection yields no healthy status |
| M144 | the HTTP acquisition path reaches the production collector |
| M145 | a foreign telemetry identity is not bound |
| M146 | the slot owner and the slot consumer are distinct |

## The non-vacuity principle

For each corrected high-priority mechanism:

1. the correct production implementation makes the witness PASS;
2. an isolated reversal of the production protection makes the witness
   FAIL;
3. the restoration makes the witness PASS again.

The reversals are recorded in `12-non-vacuity-results.json`.

The point is the difference between a test that exercises a decision and
a test that exercises a helper. The entry M132 asserted that the
production collector accepted the first of two conflicting series: the
witness required the DEFECT. The corrected M132 requires the conflict,
so the correct implementation passes and the defective one fails.

The entry M135 asserted that an enum carried a value. The corrected M135
feeds the REAL native backup metrics into a PLUGIN configured production
assessment and requires that the recoverability is NOT established. The
decision is the production one.

The entry M139 compared four extracted values. The corrected M139 compares
the evidence STATES as well, because two paths that agree on a value but
disagree on its authority did not feed identical logic.

## The production paths the witnesses exercise

| Mechanism | Production module |
| --------- | ----------------- |
| The subject authority | `src/eaw/qualification/subject.nim` |
| The registry authority | `src/eaw/qualification/validation.nim` |
| The upstream contract | `src/eaw/adapters/metrics_contract.nim` |
| The collection | `src/eaw/adapters/metrics_collector.nim` |
| The acquisition | `src/eaw/adapters/metrics_http.nim` |
| The identity and the completeness | `src/eaw/domain/telemetry_assessment.nim` |
| The archive authority | `src/eaw/domain/telemetry_archive.nim` |
| The CI gate | `src/eaw/qualification/ci_gate.nim` |

None of the corrected witnesses asserts on an auxiliary function, on a
hash comparison alone, on an enum assignment, or on a test-local
detector.
