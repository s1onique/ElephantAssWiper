# Amendment C — the CI workflow qualification

```json
{
  "act_id": "ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01",
  "actionlint": {
    "linux_amd64_digest": "023070a287cd8cccd71515fedc843f1985bf96c436b7effaecce67290e7e0757",
    "linux_amd64_digest_verified": true,
    "local_validation": {
      "digest": "2693315b9093aeacb4ebd91a993fea54fc215057bf0da2659056b4bc033873db",
      "exit_status": 0,
      "finding": "the workflow definition is valid",
      "platform": "darwin_arm64"
    },
    "version": "1.7.7"
  },
  "amendment": "C",
  "corrections": {
    "B-R01": "the aggregate job performs an INDEPENDENT checkout and BUILDS the aggregate validator from the SAME checked out source. The filesystem of a matrix job is not inherited by its dependent job.",
    "B-R02": "two explicit validation modes share the canonical receipt validation rules: the local mode compares the receipt with the ACTUAL host, the aggregate mode compares it with the EXPECTED PRODUCER.",
    "B-R03": "actionlint runs ONCE in the dedicated Linux job. The Linux AMD64 binary is never executed in the macOS ARM64 matrix job.",
    "B-R04": "the Nim distribution carries its OWN digest verification, recorded in ci/toolchain-digests.txt. The actionlint digest and the toolchain digest are DIFFERENT dependencies.",
    "artifact_custody": "the evidence collection step carries the documented if: always() condition, the artifact checksums are verified on download, and the complete successful artifact is required."
  },
  "jobs": {
    "ci-gate": {
      "name": "EAW CI Gate",
      "purpose": "the independent checkout, the build of the aggregate validator and the reconciliation of both platform receipts.",
      "runner": "ubuntu-24.04"
    },
    "qualify": {
      "platform": [
        "linux-amd64",
        "darwin-arm64"
      ],
      "purpose": "the authoritative qualification of each mandatory platform: a fresh checkout, a verified toolchain and make check.",
      "runner": "matrix"
    },
    "workflow-validation": {
      "platform": "Linux/x86_64",
      "purpose": "the semantic validation of the workflow definition. It is NOT a platform dependent qualification property, so it runs ONCE on LINUX.",
      "runner": "ubuntu-24.04"
    }
  },
  "local_gate_executions": [
    {
      "exit_status": 0,
      "expected_arch": "arm64",
      "expected_os": "Darwin",
      "meaning": "the receipt was produced on the validating host",
      "mode": "local",
      "receipt_platform": "Darwin/arm64",
      "result": "CI GATE: PASS"
    },
    {
      "exit_status": 0,
      "expected_arch": "arm64",
      "expected_os": "Darwin",
      "meaning": "the aggregate gate accepts a receipt of the EXPECTED PRODUCER, whatever the validating host is",
      "mode": "aggregate",
      "receipt_platform": "Darwin/arm64",
      "result": "CI GATE: PASS"
    },
    {
      "exit_status": 1,
      "expected_arch": "x86_64",
      "expected_os": "Linux",
      "meaning": "a receipt of a DIFFERENT producer is rejected",
      "mode": "aggregate",
      "receipt_platform": "Darwin/arm64",
      "result": "CI GATE: FAIL"
    }
  ],
  "remote_execution": "NOT EXECUTED: the remote platform qualification requires an authorised branch push, which this amendment does not authorise.",
  "subject_sha256": "b152346df9b3208f1cfc04bb33b5a922fd940dd47de3f7c5fc6399ea5b933b01",
  "tested_head": "3a12aabf343b60fb41f0a681622d26542d5591b5",
  "workflow": ".github/workflows/ci.yml"
}
```
