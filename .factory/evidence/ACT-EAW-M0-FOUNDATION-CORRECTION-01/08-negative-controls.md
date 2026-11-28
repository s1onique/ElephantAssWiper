# 08 — Negative controls (W5, closes F09 and R05, R06)

## The rule

A negative control qualifies the gate only when it exercises the PRODUCTION
MECHANISM it claims to qualify. A control that exercises an auxiliary
function is a defect: the predecessor tree carried exactly that defect
(R05).

| Control | The predecessor assertion                                   | The corrected assertion                                    |
| ------- | ----------------------------------------------------------- | ---------------------------------------------------------- |
| A03      | An empty record collection is rejected                       | The production output bound is enforced and the overflow is a dedicated outcome |
| A09      | The real digest differs from 64 zeroes                       | The production subject identity is computed and compared against the false identity |
| A10      | Two different file contents have different hashes            | The stale executable is not the qualified executable, and the build output does not change the subject |
| A11      | Editing a file changes its hash                              | The production subject recomputation detects a mid-qualification change |
| A17      | An altered license has a different hash                      | The altered license changes the PRODUCTION subject identity |
| A20      | A sleeping subprocess leaves an unrelated source file unchanged | A control that ACTUALLY modifies an isolated subject is terminated, and the production source is byte-identical |
| Q09      | Two subject digests differ                                   | A stale receipt is rejected for a different subject identity |

## The controls that were ADDED

Fifteen obligations were added, because the properties they qualify had no
witness at all:

| Control | Property                                                     |
| ------- | ------------------------------------------------------------ |
| A21     | A JSON fixture is a mandatory qualification input             |
| A22     | The subject identity is independent of the checkout location  |
| A23     | An unreadable mandatory input fails the qualification closed  |
| A24     | The production validator rejects a malformed witness record   |
| A25     | A mandatory case identity emitted by the wrong suite is rejected |
| C27     | The compatibility matrix is bounded to the researched releases |
| C28     | An unresearched operator version yields no capability claim   |
| C29     | The Pod volume-claim reference is the storage authority       |
| C30     | The CNPG ownership contract requires a controlling owner      |
| C31     | A cardinality mismatch is not an active scale operation       |
| C32     | The primary Lease is reconciled with the observed primary      |
| C33     | A retrying bootstrap Job is still active                      |
| C34     | An unknown bootstrap state is consumed by the classification  |
| C35     | The domain form of the telemetry absence obligation            |
| C36     | The SHA-256 implementation matches the published vectors       |

## The isolation

Every permanent negative control executes against an **isolated temporary
subject**. The production repository is never modified. A20 proves it: the
control modifies the isolated subject and then hangs, the control is
terminated at the deadline, and the production source is byte-identical
before and after.

## The SHA-256 known-answer test

The digest binds the qualification subject and the executable identities. A
wrong digest would silently invalidate the qualification, so the
implementation is checked against the published NIST test vectors (C36):

| Message                       | Digest                                                             |
| ----------------------------- | ------------------------------------------------------------------ |
| the empty message             | `e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855` |
| `abc`                         | `ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad` |
| the 56 character message      | `248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1` |
| one million `a` characters    | `cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0` |

The vectors were independently confirmed with `shasum -a 256`.
