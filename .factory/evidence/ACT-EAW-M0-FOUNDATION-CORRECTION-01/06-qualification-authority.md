# 06 — Qualification authority (W5, closes F08, F09, F10 and F14/F15)

## The canonical registry

`tests/support/registry.nim` is the single source of truth:

```nim
MandatoryWitness* = object
  id*: string
  suite*: string
  description*: string
  caseId*: string
```

| Family                       | Count | Identifiers     |
| ---------------------------- | ----- | --------------- |
| Original M0                  | 30    | T01–T30        |
| Foundation correction         | 26    | C01–C26        |
| Process runner               | 10    | P01–P10        |
| Qualification                |  9    | Q01–Q09        |
| Addendum A                   | 20    | A01–A20        |
| **Total**                    | **95** |                |

## Structured execution records are the authority

The human readable PASS/FAIL lines are presentation only. The authoritative
artefact is the structured record that each suite prints on stdout:

```json
{
  "schema_version": "eaw.witness/v1",
  "suite": "integration",
  "witness_id": "T20",
  "case_id": "subprocess-output-overflow",
  "status": "passed",
  "description": "output beyond the configured bound is rejected",
  "assertions_executed": 1,
  "assertions_failed": 0,
  "assertion_id": "T20#42"
}
```

The receipt generator rejects a record that is malformed, that failed, that
was skipped, that executed no assertion, or whose identity is duplicated.

## The authoritative sequence

`tools/receipt.nim` owns the whole sequence, and `make check` invokes it:

1. **Compute the subject identity.** The digest covers the complete tracked
   qualification subject: `src/`, `tests/`, `tools/`, `Makefile`,
   `eaw.nimble`, `LICENSE`, `AGENTS.md`, `README.md` and
   `.github/workflows/`. Only the evidence files are excluded, because
   committing a receipt must not invalidate its own subject.
2. **Build the qualification executables.** `make check` builds them
   before the receipt runs.
3. **Record the executable identities.** The SHA-256 digest of every suite
   binary is recorded.
4. **Execute all mandatory suites.** Bounded execution, structured records.
5. **Validate the coverage and the outcomes.** The executed identities are
   reconciled with the registry. A missing, failed, skipped or unknown
   identity prohibits the qualification.
6. **Recompute the subject and the executable identities.** A change during
   the qualification is detected.
7. **Publish the receipt.** Only then does `make check` print
   `QUALIFICATION: PASS`.

## A caller-supplied subject is an expectation, not an authority

`receipt --subject X` verifies that the computed identity equals `X`. It
never *becomes* the identity. A false value is rejected:

```
QUALIFICATION: FAIL
  the supplied subject identity does not match the computed one
```

## The receipt that the predecessor would have accepted

| Suite behaviour                                  | Predecessor receipt | Corrected receipt |
| ------------------------------------------------ | ------------------- | ----------------- |
| All suites exit 0 without executing a witness    | Passed              | Failed            |
| `T20` is never executed                          | Passed              | Failed            |
| A suite prints `FAIL T20` but exits 0            | Passed              | Failed            |
| A suite emits an arbitrary witness ID            | Counted             | Failed            |
| Old test binaries execute successfully            | Passed              | Failed (digest)   |
| An unrelated subject OID is supplied             | Accepted            | Failed            |

## Negative controls in isolation

Every permanent negative control executes against an **isolated temporary
subject**. `tests/contract/gates_test.nim` no longer overwrites
`tests/unit/main.nim` and no longer creates a probe under
`src/eaw/domain/`. It copies the subject into a temporary directory, mutates
the copy and deletes it afterwards. Two witnesses assert that the production
sources are byte-identical before and after the controls.

## The source gates fail closed

| Predecessor                                     | Corrected                                          |
| ----------------------------------------------- | -------------------------------------------------- |
| `countLines` returned `-1` on a read failure and the caller accepted it | An unreadable file is a failure. |
| The forbidden-runtime scanner discarded read failures | An unreadable file is a failure.               |
| The license check verified existence only        | The license digest is verified against the recorded value. |
| A missing source root was an empty scan          | A missing source root is a failure.                 |
