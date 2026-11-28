# 00 — Entry state

ACT: `ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01`
Amendment: B
Addendum: 01
Branch: `act/eaw-m1-telemetry-01`

| Parameter | Value |
| --------- | ----- |
| Entry HEAD | `1a03bc4e118f60a1360d6d96c5c142140083a874` |
| Entry subject | the collapsed one-file subject of the entry receipt |
| Toolchain | Nim 2.2.4, Darwin arm64 |
| Qualification path | `make check` |

## The entry state, as measured

The entry receipt
(`.factory/evidence/ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01/05-qualification-receipt.json`)
is preserved byte-for-byte. It is evidence of the original defect, and it
is NOT retroactively repaired.

Its recorded facts:

| Field | Entry value |
| ----- | ----------- |
| `act_id` | `ACT-EAW-M0-FOUNDATION-CORRECTION-01` |
| `amendment` | `B` |
| `subject_files` | `1` |
| `subject_authority` | `git` |
| `mandatory_witnesses_required` | `190` |
| `mandatory_witnesses_executed` | `190` |
| `distinct_witnesses` | `150` |
| `assertions_executed` | `613` |

The `190` and the `150` differ by exactly the number of M1 and CI
obligations: the registry appended the same family twice.

## The historical evidence is preserved

| Receipt | Status |
| ------- | ------ |
| `ACT-EAW-M0-FOUNDATION-AND-CNPG-RECON-01/05-test-receipt.json` | unchanged |
| `ACT-EAW-M0-FOUNDATION-CORRECTION-01/09-test-receipt.json` | unchanged |
| `ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01/05-qualification-receipt.json` | unchanged |
| `ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01/amendment-a-ci/` | unchanged |

## The upstream authority

| Item | Value |
| ---- | ----- |
| Project | `cloudnative-pg/cloudnative-pg` |
| Release | `v1.30.2` |
| Commit | `30cca36d32328a78dc96c51db966ce629d5b72db` |
| `config/manager/default-monitoring.yaml` | `3beb84f14cf22f2091b8c16216244b6d65072f9d27acba524773e97d4288bd28` |
| `docs/src/monitoring.md` | `25f194233f2e6ef590302fd4dac233cce229d445cb5e3e63bb83f93e69e29287` |
| `pkg/management/postgres/webserver/metricserver/wal.go` | `06f3c60ec40ea520cf2fede488196f9feaa0640437285da6adc202c8d966c787` |
