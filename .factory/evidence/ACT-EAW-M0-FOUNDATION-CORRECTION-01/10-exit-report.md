# 10 — Exit report

```
ACT_ID: ACT-EAW-M0-FOUNDATION-CORRECTION-01
ENTRY_HEAD: 6a8ec8b61a575d2f16333ae13e071d5b411a96fa
TESTED_CODE_HEAD: 9d80b1d2ea495ddc4505dbd9f174188cc0098e19
SUBJECT_SHA256: c54c78a9b1e17d3253fa357377d6f2f51d1adfc0e7c0235dc7ded480adf59955
FINAL_HEAD: 9d80b1d2ea495ddc4505dbd9f174188cc0098e19
```

The subject identity is the SHA-256 content digest of the complete tracked
qualification subject. It covers the repository-relative path, the mode and
the content digest of every tracked input, including every JSON fixture. It
does NOT depend on the checkout location: two clones of the same commit
produce the same identity. 161 tracked files participate. The exclusion
policy is: `.factory/evidence/`, `bin/` and `.nimcache/` are excluded,
because committing a receipt must not invalidate its own subject and because
the build outputs are derived, not inputs. Nothing else is excluded.

The subject identity is NOT a Git tree OID. The two schemes are documented
separately and the historical value is never rewritten.

## The findings

```
RESIDUAL_FINDINGS_REPRODUCED: 13
RESIDUAL_FINDINGS_REFUTED: 0
RESIDUAL_FINDINGS_CLOSED: 13
RESIDUAL_FINDINGS_OPEN: 0

MANDATORY_OBLIGATIONS_REQUIRED: 110
MANDATORY_OBLIGATIONS_SATISFIED: 110
ASSERTIONS_EXECUTED: 498
```

Every one of the thirteen findings of the independent review was
reproduced against the unchanged entry HEAD before any correction was
applied, and every one of them is closed. The reproduction ledger records
the executable evidence.

The mandatory obligation count rose from 95 to 110. The baseline of 95 is
retained: no obligation was removed and no existing witness was renumbered.
Fifteen obligations were ADDED, because the properties they qualify had no
witness at all:

| Witness | Property                                              |
| ------- | ----------------------------------------------------- |
| A21     | A JSON fixture is a mandatory qualification input     |
| A22     | The subject identity is independent of the checkout    |
| A23     | An unreadable mandatory input fails the qualification  |
| A24     | The production validator rejects a malformed record   |
| A25     | A witness emitted by the wrong suite is rejected       |
| C27     | The compatibility matrix is bounded to researched releases |
| C28     | An unresearched operator version yields no claim      |
| C29     | The Pod volume-claim reference is the storage authority |
| C30     | The ownership contract requires a controlling owner   |
| C31     | A cardinality mismatch is not a scale operation       |
| C32     | The primary Lease is reconciled with the primary       |
| C33     | A retrying bootstrap Job is still active               |
| C34     | An unknown bootstrap state is consumed                 |
| C35     | The domain form of the telemetry absence obligation   |
| C36     | The SHA-256 implementation matches the published vectors |

## The terminal demonstrations

| Demonstration                      | Required result                      | Observed                                          |
| ---------------------------------- | ------------------------------------ | ------------------------------------------------- |
| Fixture content changes            | Subject identity changes             | The identity changed when a JSON fixture changed     |
| Checkout path changes              | Subject identity remains identical   | Two clones: `a9825ce23e7c…` and `a9825ce23e7c…` |
| Stale executable                   | Qualification rejects                | "the executable 'test_integration' changed during the qualification" |
| Malformed witness                  | Production validator rejects         | A24: rejected                                      |
| Disabled output protection         | Corrected witness fails              | A03: the bound is enforced and the overflow is a dedicated outcome |
| Hung runner                        | Supervisor terminates it             | A12: "deadline-exceeded", exit 3                  |
| Parent-exits-first scenario        | Non-success outcome and cleanup      | P06: `poDeadlineExceeded`, `descendantsSurvived = false` |
| Foreign PVC                        | Not accepted as authoritative storage | C29: the orphan claim is not associated           |
| Conflicting lifecycle evidence     | No falsely healthy topology          | C31/C32/C34: UNKNOWN                              |
| Unknown CNPG version               | No supported capabilities            | C27/C28: `csUnknown`                              |
| Receipt/report identity            | Exact agreement                      | The report carries the receipt subject verbatim   |
| Complete clean-build qualification | Pass                                 | `QUALIFICATION: PASS`                              |

## The state of each finding

```
CANONICAL_SUBJECT: PASS (161 tracked inputs, Git-derived manifest, relative paths)
FIXTURE_BINDING: PASS (a JSON fixture change alters the subject identity)
CHECKOUT_INDEPENDENCE: PASS (two clones produce one identity)
EXECUTABLE_PROVENANCE: PASS (the receipt builds every executable and rechecks it)
SHARED_VALIDATOR: PASS (one validator, used by the receipt and by the controls)
WATCHDOG_NON_VACUITY: PASS (the supervisor terminates the group it owns)
PROCESS_GROUP_CLEANUP: PASS (no descendant survived the cleanup)
PVC_IDENTITY: PASS (the Pod volume-claim reference is the authority)
LIFECYCLE_AUTHORITY: PASS (the Job conditions, the Lease and the bootstrap flag are consumed)
COMPATIBILITY_AUTHORITY: PASS (an explicit, researched matrix)
RECEIPT_CONSISTENCY: PASS (the report carries the receipt subject verbatim)
```

## The suite breakdown

| Suite          | Exit code | Assertions |
| -------------- | --------- | ---------- |
| unit           | 0         | 130        |
| integration    | 0         | 180        |
| contract       | 0         | 90         |
| process        | 0         | 37         |
| qualification  | 0         | 61         |
| **Total**      |           | **498**    |

## The execution sequence

The receipt generator owns the complete sequence, and `make check` invokes
it:

1. Freeze and identify the qualification inputs.
2. Build every executable from those inputs.
3. Record the executable identities.
4. Execute every mandatory suite.
5. Validate the actual execution records.
6. Recheck the subject and the executable identities.
7. Publish the qualification receipt.

`make check` runs its prerequisites in sequence, so the receipt can never
race the compilation. The ordinary receipt is written into the ignored
`build/evidence/` directory; the committed receipt is promoted explicitly
with `make promote-receipt`.

## Two defects that the review did not name

The reproduction of the process runner surfaced two further defects that the
review had not listed. Both are closed.

**The argument vector could be freed by the garbage collector.** A
`cstring` is a raw pointer: it does not keep the Nim string alive. If the
collector ran between the construction of the argument vector and the
`exec`, the argument data was freed and the child received garbage. The
argument vector is now allocated in C memory, which the collector cannot
reach.

**The bounded pause was sixty seconds, not sixty milliseconds.** The
runner used `posix.sleep`, which takes SECONDS, for a grace period that was
meant to be milliseconds. Every bounded pause of the predecessor runner was
therefore sixty seconds long. The pause now uses the millisecond sleep.

```
MACOS_QUALIFICATION: PASS (macOS, arm64, Nim 2.2.4)
LINUX_QUALIFICATION: NOT_EXECUTED

KUBERNETES_MUTATIONS: 0
POSTGRESQL_MUTATIONS: 0
PUSHED: false
MERGED: false

VERDICT: GO_M1_TELEMETRY
```

## BLOCKERS

None.

## KNOWN_LIMITATIONS

1. **The Linux AMD64 qualification was not executed.** This environment is
   macOS ARM64. The process runner uses POSIX `fork`, `execv`, `poll`,
   `fcntl`, `waitpid` and `kill`, all of which are available on Linux, but
   that claim has not been executed here. The status is **unqualified**,
   not passed.
2. **No live Kubernetes or PostgreSQL observation was performed.** The
   qualification is entirely offline.
3. **The live adapter has not been executed against a real API server.**
4. **The CNPG compatibility contract covers the researched releases only.**
   A release outside the researched families yields `csUnknown` for every
   capability, which is the safe reading, but it is not a qualification of
   that release.
5. **The PostgreSQL telemetry is still absent.** The healthy verdict is
   unreachable in M0 by construction.
6. **The GitHub Actions workflow was not executed.** The range check now
   resolves its base explicitly and fails when the base is absent, but no
   workflow run was observed.
7. **A descendant that escapes the process group cannot be terminated by the
   group signal.** A process that leaves the group voluntarily, or that is
   unkillable, survives the cleanup. The runner reports
   `descendantsSurvived` in that case, and the invocation is then never
   reported as a successful completion.
8. **A child that cannot be reaped immediately is reported, not waited for.**
   The reaping is bounded, and an unreaped child fails the cleanup.

## What this verdict authorizes

`GO_M1_TELEMETRY` authorizes proceeding to read-only telemetry development.
It does **not** authorize production access, and it does not authorize any
remediation. No executor exists in this tree, and the `C25` witness asserts
that no mutating `kubectl` call appears in any production source.
