# 07 — Exit report

ACT: `ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01`
Amendment: B
Addendum: 01
Branch: `act/eaw-m1-telemetry-01`

## The verdicts

```
M1_VERDICT: M1_TELEMETRY_READY_LIVE_QUALIFICATION_PENDING
CI_VERDICT: CI_CONFIGURED_REMOTE_PENDING
```

The M1 telemetry implementation is compatible with the real CloudNativePG
exporter at the pinned release, its operational acquisition path exists,
and the local qualification passes. The live qualification against a real
cluster is NOT performed: no live Kubernetes access is authorised under
this amendment.

The CI workflow is corrected and configured for its first remote
execution. The remote execution itself has NOT happened: no push is
authorised.

## The exact head qualification

| Item | Value |
| ---- | ----- |
| Entry HEAD | `1a03bc4e118f60a1360d6d96c5c142140083a874` |
| Production commit | `d0453923a8169282d38d83788d4fa0e64e926326` |
| Tested HEAD | `d0453923a8169282d38d83788d4fa0e64e926326` |
| Subject SHA-256 | `77b06af24870e8470f3a6441b3df809c885f1237e4658c0f69e3b49b4d0d33af` |
| Registry SHA-256 | `239512d7aa4702da8ecdb666d75a696edeaae3c540cf3d6c2273deff83655680` |
| Qualification run identity | `f9466b35f3c06f442cc7268039acda589576b50981453b8626d8914ac2ce0a26` |
| Platform | Darwin arm64, Nim 2.2.4 |
| Status | `passed` |

## The mandatory obligation mapping

| Metric | Value |
| ------ | ----- |
| Registry entries | 156 |
| Unique mandatory obligations | 156 |
| Duplicate registry identities | 0 |
| Satisfied mandatory obligations | 156 |
| Distinct executed witness identities | 156 |
| Distinct witness and case pairs | 207 |
| Assertion records | 710 |

The entry reported 190 mandatory obligations against 150 distinct
witnesses. The corrected registry registers every obligation EXACTLY ONCE:
156 entries, 156 distinct identities, zero duplicates.

The 710 assertion records exceed the 156 distinct identities because a
witness that is executed once per scenario produces one record per
scenario. The distinct WITNESS and CASE pairs are the count that
identifies an execution.

## The subject path conservation

```
SUBJECT_PATH_CONSERVATION: EQUAL
  expected tracked qualification paths = 205
  successfully parsed Git index paths   = 205
  successfully hashed subject paths     = 205
  published manifest paths             = 205
  uncovered tracked paths              = 0
  duplicate published paths            = 0
  entries without a content digest     = 0
```

The entry subject held ONE file. The corrected subject holds every
tracked qualification input, including the JSON fixtures, the ``.prom``
fixtures, the Makefile and the CI workflow.

## The subject mutation controls

| Control | Result |
| ------- | ------ |
| A valid Git repository with several files | every eligible path appears exactly once |
| A changed production source file | the subject digest changes |
| A changed JSON fixture | the subject digest changes |
| A changed ``.prom`` fixture | the subject digest changes |
| A changed Makefile | the subject digest changes |
| A changed CI workflow | the subject digest changes |
| A deleted tracked file | the qualification fails closed |
| A filename containing a newline | the path is represented correctly |
| Two independent clean clones | the same subject digest |
| An unmerged Git index | the qualification fails closed |
| The newline split restored in an isolated subject | the manifest collapses and the reconciliation reports the uncovered paths |

The last control is exercised by the M108 witness, which reads the
PRODUCTION manifest of the real repository and reconciles it against the
Git index.

## The receipt identity

```
RECEIPT_IDENTITY:
  schema_version: eaw.receipt/v2
  act_id: ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01
  amendment: B
  tested_head: d0453923a8169282d38d83788d4fa0e64e926326
  subject_sha256: 77b06af24870e8470f3a6441b3df809c885f1237e4658c0f69e3b49b4d0d33af
  subject_authority: git
  registry_sha256: 239512d7aa4702da8ecdb666d75a696edeaae3c540cf3d6c2273deff83655680
  qualification_run_id: f9466b35f3c06f442cc7268039acda589576b50981453b8626d8914ac2ce0a26
  platform: Darwin/arm64
  nim_version: 2.2.4
```

The ACT identity is EXPLICITLY supplied. An ordinary ``make check``
produces a generic receipt with no ACT metadata, and a receipt never
silently inherits the metadata of a historical ACT.

The tested commit and the evidence commit are DISTINCT. The receipt never
requires a self-referential commit identity.

## The CI minimal receipt rejection

```
CI_MINIMAL_RECEIPT_REJECTION: PASS
```

The document

```json
{ "status": "passed", "assertions_executed": 1 }
```

is rejected by the PRODUCTION gate with eight distinct reasons: the
mandatory witnesses are not all covered, the receipt carries no schema
version, no platform identity, no subject identity and no registry
identity, the mandatory suites are not all covered, the receipt carries
no identity for the executables, and it publishes no subject manifest.

## The witness non-vacuity

```
WITNESS_NON_VACUITY: PASS
```

Nine high-priority mechanisms were audited. For each of them the correct
production implementation makes the witness PASS, an isolated reversal of
the production protection makes the witness FAIL, and the restoration
makes it PASS again. The reversals are recorded in
``12-non-vacuity-results.json``.

The witnesses that previously required the DEFECTIVE behaviour were
rewritten, not preserved verbatim. M132 required the production collector
to ACCEPT the first of two conflicting series; it now REQUIRES the
conflict.

## The historical evidence

Every historical ACT receipt is preserved byte-for-byte. The M1 receipt
still carries its incorrect metadata and its incorrect counters: it is
evidence of the original defect, and it was not retroactively repaired.

| Receipt | Status |
| ------- | ------ |
| `ACT-EAW-M0-FOUNDATION-AND-CNPG-RECON-01/05-test-receipt.json` | unchanged |
| `ACT-EAW-M0-FOUNDATION-CORRECTION-01/09-test-receipt.json` | unchanged |
| `ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01/05-qualification-receipt.json` | unchanged |

## The repository state

| Item | Value |
| ---- | ----- |
| Working tree | clean |
| Push | NOT performed |
| Merge | NOT performed |
| Live Kubernetes access | NOT performed |
| PostgreSQL mutation | NOT performed |
| Remediation executor | NOT present |

## The recommendation

The M1 telemetry is ready for its live qualification. The next step is the
authorised branch push, the remote Linux qualification, and then a
READ-ONLY observation of an actual CNPG cluster, which is the step that a
single genuine exporter capture would confirm.

```
git push -u origin HEAD:refs/heads/act/eaw-m1-telemetry-01
```
