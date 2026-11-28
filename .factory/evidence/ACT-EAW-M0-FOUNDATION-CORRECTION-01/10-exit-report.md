# 10 — Exit report

```
ACT_ID: ACT-EAW-M0-FOUNDATION-CORRECTION-01
ENTRY_HEAD: d3351afd6c65b7970a05120caa1fe83ab5d3afa2
TESTED_CODE_HEAD: b9c7d5917513419aaccb765d7efaae38bbf6fc4c
SUBJECT_TREE_OID: 25ccb7ff30a8befd43f6a56cfbbb1c277de1a0c5d9ea4e2639dd4fedd9c09cd3
FINAL_HEAD: b9c7d5917513419aaccb765d7efaae38bbf6fc4c
```

The subject identity is the SHA-256 content digest of the complete tracked
qualification subject: `src/`, `tests/`, `tools/`, `Makefile`, `eaw.nimble`,
`LICENSE`, `AGENTS.md`, `README.md` and `.github/workflows/`. It is
reproducible on any checkout and does not depend on the tree OID convention.
37 tracked files participate. The exclusion policy is: the
`.factory/evidence/` directory, `bin/` and `.nimcache/` are excluded, because
committing a receipt must not invalidate its own subject. Nothing else is
excluded.

```
FINDINGS_REPRODUCED: 20
FINDINGS_REFUTED: 0
FINDINGS_CORRECTED: 20
FINDINGS_OPEN: 0

MANDATORY_WITNESSES_REQUIRED: 95
MANDATORY_WITNESSES_EXECUTED: 95
MANDATORY_WITNESSES_FAILED: 0
MANDATORY_WITNESSES_SKIPPED: 0
ASSERTIONS_EXECUTED: 415

PROCESS_QUALIFICATION: PASS (P01-P10, A01, A02, A14)
QUALIFICATION_NEGATIVE_CONTROLS: PASS (Q01-Q09, A03-A13, A15-A20)
LINUX_QUALIFICATION: NOT_EXECUTED
MACOS_QUALIFICATION: PASS (macOS 23.6.0, arm64, Nim 2.2.4)
PATCH_HYGIENE: PASS
SECRET_SCAN: PASS
SOURCE_LENGTH_GATE: PASS (500 lines)

LIVE_RECON: NOT_EXECUTED
KUBERNETES_MUTATIONS: 0
POSTGRESQL_MUTATIONS: 0
PUSHED: false
MERGED: false

VERDICT: GO_M1_TELEMETRY
```

## The addendum counters

```
T20_PREDECESSOR_NON_VACUITY: CONFIRMED
T20_CORRECTED_OVERFLOW_WITNESS: PASS

MANDATORY_OBLIGATIONS_REQUIRED: 95
MANDATORY_OBLIGATIONS_SATISFIED: 95
DISTINCT_TEST_CASES_EXECUTED: 95
ASSERTIONS_EXECUTED: 415

STRUCTURED_EXECUTION_RECORDS: 415
SUBJECT_BINDING: PASS (computed, never supplied)
EXECUTABLE_BINDING: PASS (SHA-256 of every suite binary)
STALE_RECEIPT_REJECTION: PASS (Q09)
STALE_EXECUTABLE_REJECTION: PASS (A10)
QUALIFICATION_DEADLINE: PASS (120s per suite, 16 MiB output bound)
NEGATIVE_CONTROL_ISOLATION: PASS (A20)
LICENSE_IDENTITY: PASS (SHA-256 verified)
```

`T20_PREDECESSOR_NON_VACUITY: CONFIRMED` records the executable
reproduction of the vacuous witness:

```
$ sleep -c "printf 'aaaa...'"
sleep: invalid option -- 'c'
exit=1
```

The predecessor test passed because the command failed for an unrelated
reason. The corrected witness uses the deterministic Nim helper, writes
65536 bytes against a 1024 byte bound and asserts the dedicated
`poOutputLimitExceeded` outcome.

## Suite breakdown

| Suite          | Exit code | Assertions |
| -------------- | --------- | ---------- |
| unit           | 0         | 85         |
| integration    | 0         | 180        |
| contract       | 0         | 84         |
| process        | 0         | 24         |
| qualification  | 0         | 42         |
| **Total**      |           | **415**    |

## BLOCKERS

None.

## KNOWN_LIMITATIONS

1. **The Linux AMD64 qualification was not executed.** This environment is
   macOS ARM64. The Linux qualification is recorded as **unqualified**, not
   as passed. The process runner uses POSIX `fork`, `execvp`, `poll`,
   `fcntl`, `waitpid` and `kill`, all of which are available on Linux, but
   that claim has not been executed here.
2. **No live Kubernetes or PostgreSQL observation was performed.** The
   qualification is entirely offline. The live adapter was exercised only
   through its classification and scope logic.
3. **The live adapter has not been executed against a real API server.** The
   mocked and the fixture paths share the production normalization, but the
   `kubectl` invocation itself was never run against a cluster.
4. **The CNPG compatibility contract covers the releases that were read.**
   An operator version outside the documented range yields `csUnknown` for
   every capability, which is the safe reading, but it is not a
   qualification of that version.
5. **The PostgreSQL telemetry is still absent.** The healthy verdict is
   unreachable in M0 by construction. M1 must supply the replication and
   archive evidence before any overall health claim is possible.
6. **The GitHub Actions workflow was not executed.** The three pinned action
   SHAs were verified to exist and to resolve to the intended actions, but
   no workflow run was observed. Push authorization is absent.
7. **The subject identity is a content digest, not a Git tree OID.** The
   predecessor tree OID reported by the review could not be reproduced from
   the local repository, so the correction binds to a digest that is
   reproducible on any checkout.

## What this verdict authorizes

`GO_M1_TELEMETRY` authorizes proceeding to read-only telemetry development.
It does **not** authorize production access, and it does not authorize any
remediation. No executor exists in this tree, and the `C25` witness asserts
that no mutating `kubectl` call appears in any production source.
