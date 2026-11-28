# 00 — The entry state of Amendment A

## The contract

```
ACT_ID: ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01
AMENDMENT: A
TITLE: GITHUB_ACTIONS_CI_QUALIFICATION

REPOSITORY: s1onique/ElephantAssWiper
BRANCH: act/eaw-m1-telemetry-01
BASELINE_HEAD: 5bc3450a3688c20f5aa583b920054a28ddf8303c

CI_PROVIDER: github-actions
RUNNER_PROVIDER: github-hosted
NIM_VERSION: 2.2.4

MANDATORY_PLATFORMS:
  - linux-amd64
  - darwin-arm64

OPTIONAL_PLATFORMS:
  - linux-arm64
```

## The relationship to the parent ACT

This amendment supplements the parent M1 ACT. It does not replace its
telemetry requirements and it does not reopen the accepted architecture.

The parent M1 ACT was executed first and its work is preserved. The
amendment was implemented on top of the completed parent work, at the head
`53f31bc6657b1fd3ee8396ff3924c8d3f07b36c7`.

## The reconnaissance

| Artifact | What it was read for |
| -------- | -------------------- |
| `.github/workflows/ci.yml` | The existing workflow: a single Linux AMD64 job that built, ran `make check`, smoke tested the executable and scanned for secrets. |
| `Makefile` | The qualification entry point. `make check` is the single authoritative path. |
| `eaw.nimble` | Every Nimble task delegates to the Makefile, so there is exactly one qualification path. |
| `AGENTS.md` | The repository contract: Nim only, 500 physical lines, a pure domain, no mutations, bounded subprocesses, no push and no merge. |
| `tools/receipt.nim` | The authoritative receipt generator and the single source of truth for the qualification rules. |
| `src/eaw/qualification/` | The production qualification rules that the negative controls and the CI gate both import. |
| `.gitignore` | The ordinary qualification output goes into the ignored `build/` directory. |

### What the reconnaissance found

The predecessor workflow was real, but it qualified ONE platform. The
recurring Linux AMD64 qualification gap therefore remained open, and the
workflow had no aggregate gate, no platform verification and no evidence
artifact.

### The GitHub reconnaissance

The read-only GitHub reconnaissance was NOT executed: no authentication
was available in the execution environment, and `gh` is not installed. The
reconnaissance commands of the amendment are therefore NOT satisfied.

The consequence is recorded honestly in the exit report: the remote run
has not been observed, and the CI verdict is
`CI_CONFIGURED_REMOTE_PENDING`.
