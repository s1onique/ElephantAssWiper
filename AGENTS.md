# AGENTS.md

This file is the contract for automated agents working on Elephant Ass Wiper.
It is short on purpose. The rules below are the ones that are easy to break
by accident.

## The one-sentence mission

EAW observes CloudNativePG clusters read-only and reports **exactly** what it
knows. Never more.

## Hard rules

1. **Nim only.** No Python, Go, Rust or Node.js runtime dependencies. Prefer
   the Nim standard library. Any external dependency needs a documented
   justification, a pinned version and a license review.

2. **Maximum 500 physical lines per handwritten source or test file.** The
   gate enforces this. If a file grows past the limit, split it.

3. **The domain is pure.** `src/eaw/domain/` must not import an adapter,
   read a file, query a clock or access the network. Timestamps and
   observations are inputs, never fetched.

4. **Unknown is not healthy.** Missing, unsupported, unavailable and
   conflicting evidence must be represented explicitly and must never
   collapse into a healthy reading. This is the single most important rule
   in the repository.

5. **No mutations.** Not even a dry-run mutation. EAW observes. It does not
   act. No executor exists, and a placeholder that bypasses the safety
   invariants is worse than no executor at all.

6. **No shell interpolation.** Externally supplied values reach a
   subprocess as separate argv entries, never as part of a command string.

7. **Bound every subprocess.** A deadline, a bounded output capture and child
   cleanup. The `--request-timeout` flag alone does not bound the lifetime
   of the child process.

8. **Never mistake an error for an empty result.** Permission denied, a
   timeout, a malformed response and an unsupported API are all distinct
   from "there are no resources".

9. **Commit only sanitized or synthetic evidence.** The repository is
   public. Raw production manifests, Pod addresses, internal hostnames,
   incident logs, credentials and kubeconfig data must never be committed.

10. **Do not push and do not merge.** Prepare the change and stop.

## Workflow

```
make build     # build bin/eaw
make test      # mandatory offline tests
make check     # the authoritative gate: lint plus all tests
```

`make check` is the single source of truth. If it does not pass, the change
is not finished.

## Adding a scenario

1. Add a fixture under `tests/fixtures/<scenario>/`.
2. Add the expected lifecycle, verdict and statuses to the table in
   `tests/integration/fixtures_test.nim`.
3. Add the domain-level witness to `tests/unit/main.nim`.
4. Rerun `make check`.

## The qualification

The qualification has ONE authority. The production rules live in
`src/eaw/qualification/`; the receipt generator and the negative controls
both import them. A second implementation of the qualification rules is a
defect, not a convenience.

The receipt generator owns the complete sequence: it freezes the
qualification inputs, builds every executable from them, records the
executable identities, executes every mandatory suite, validates the actual
execution records, rechecks the subject and the executable identities, and
only then publishes the receipt.

An ordinary `make check` writes the receipt into the ignored
`build/evidence/` directory. The committed evidence is never overwritten by
an ordinary run. Use `make promote-receipt` to publish it deliberately.

The subject identity is the SHA-256 content digest of the complete tracked
qualification subject, derived from the Git manifest. It covers every
tracked input, including the JSON fixtures, and it does not depend on the
checkout location.

## Changing the output schema

The machine-readable output carries a `schema_version`. A change that breaks
the schema must bump it, and the contract tests in `tests/contract/` must be
updated in the same commit.

## CNPG compatibility

The operator changes its lifecycle semantics between releases. Read
`docs/cnpg-compatibility.md` before interpreting any CNPG status field.
Never hardcode an assumption about a CNPG internal that has not been
verified against the deployed version.
