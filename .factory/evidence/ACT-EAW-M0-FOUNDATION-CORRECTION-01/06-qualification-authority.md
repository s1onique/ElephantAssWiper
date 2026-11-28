# 06 — Qualification authority (W1, closes F08, F09, F10, F14/F15 and R01–R05, R11)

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
| Foundation correction         | 35    | C01–C35        |
| Process runner               | 10    | P01–P10        |
| Qualification                |  9    | Q01–Q09        |
| Addendum A                   | 25    | A01–A25        |
| **Total**                    | **109** |              |

The registry records the SUITE that owns each obligation. A witness that is
executed by a different suite does not satisfy the obligation it claims
(R04).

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
  "assertion_id": "T20/subprocess-output-overflow#42"
}
```

The assertion identity binds the witness, the case and the ordinal, so it is
unique within the suite even when two harnesses of the same suite run.

## ONE validator

The predecessor tree carried TWO validators: the receipt generator checked
that a field existed, while the test module checked its value. A record with
an unknown schema version and a nonzero failed-assertion count therefore
satisfied the production validator (R04).

There is now exactly ONE implementation:

| Module                                   | Responsibility                        |
| ---------------------------------------- | ------------------------------------ |
| `src/eaw/qualification/validation.nim`   | The production rules                  |
| `tools/receipt.nim`                      | Imports and applies them              |
| `tests/qualification/*.nim`              | Imports and applies them              |

The validator rejects a malformed record, a failed record, a skipped
record, a record without an assertion, a record with a failed assertion, a
record with an unknown schema version, a duplicated identity and a record
emitted by the wrong suite.

## The subject contract

The subject identity is the SHA-256 content digest of the complete tracked
qualification subject. The manifest is derived from Git, because Git is the
only authority on what is tracked.

| Property                        | Enforced by                          |
| ------------------------------- | ------------------------------------ |
| Every tracked input participates | A21 (a JSON fixture changes it)      |
| JSON fixtures participate        | A21                                   |
| The checkout location is absent  | A22 (two clones, one identity)       |
| An unreadable input is a failure| A23                                   |
| The build output does not count | A10                                   |

The digest binds the repository-relative path, the mode and the content
digest of every entry. The absolute path of the checkout never participates.

## The authoritative sequence

`tools/receipt.nim` owns the whole sequence, and `make check` invokes it:

1. **Freeze and identify the qualification inputs.** The subject identity
   is computed from the Git-derived manifest.
2. **Build the executables from those inputs.** A build failure prohibits
   the qualification: the receipt never executes a binary whose provenance
   it cannot establish (R03).
3. **Record the executable identities.** The SHA-256 digest of every
   executable, including the CLI, the deterministic helper, the independent
   supervisor and the gate executables.
4. **Execute all mandatory suites.** Bounded execution, structured records.
5. **Validate the actual execution records.** The shared validator and the
   coverage reconciliation.
6. **Recompute the subject and the executable identities.** A change during
   the qualification is detected.
7. **Publish the qualification receipt.** Only then does `make check` print
   `QUALIFICATION: PASS`.

## Receipt custody

An ordinary `make check` writes the receipt into the ignored
`build/evidence/` directory. The committed historical evidence is never
overwritten by an ordinary run (R11). `make promote-receipt` publishes it
deliberately, when an ACT closes.

## Negative controls in isolation

Every permanent negative control executes against an **isolated temporary
subject**. The production tree is never modified. A20 terminates a control
that ACTUALLY modifies the isolated subject and asserts that the production
source is byte-identical (R05).
