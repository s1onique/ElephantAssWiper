# 07 — The cross-platform reconciliation

## The rule

The reconciliation compares the receipts of the mandatory platforms. It is
not executed, because only one platform has run.

## The expected relationships

| Property | The expected relationship |
| -------- | ------------------------ |
| The tested commit | Identical |
| The canonical subject SHA-256 | Identical |
| The mandatory obligation registry | Identical for the common obligations |
| The required common witness coverage | Identical |
| The platform identity | Different, as expected |
| The executable SHA-256 | May differ |
| The assertion count | May differ only for the documented platform-specific cases |
| The qualification verdict | PASS on both platforms |

The subject identity is a pure function of the CONTENT of the tracked
qualification subject. It therefore does not depend on the checkout
location, and it does not depend on the platform. Two platforms that
check out the same commit MUST report the same subject identity.

## Why it is not established

Only the macOS ARM64 platform has run, and only locally. A macOS success
CANNOT substitute for the Linux qualification, and a Linux success
CANNOT conceal a macOS regression. The reconciliation therefore remains
pending, and the exit report says so.

## The platform-specific witnesses

No platform-specific witness was introduced. The POSIX runner is the only
platform-sensitive component, and its witnesses are exercised on every
platform. If a platform-specific witness becomes necessary, it is
registered with an explicit applicability, so that an INAPPLICABLE
platform witness is distinguishable from an ACCIDENTALLY SKIPPED mandatory
witness.

## The negative controls

The controls of the amendment are registered in the mandatory registry and
are executed by the qualification suite, so they are covered on every
platform:

| ID | The demonstration | The state |
| -- | ----------------- | -------- |
| CI01 | An incorrect expected architecture rejects the qualification | PASS |
| CI02 | A missing mandatory witness fails the actual qualification entry point | PASS |
| CI03 | A missing or invalid receipt cannot produce a successful CI gate | PASS |
| CI04 | A failed mandatory platform cannot produce an aggregate success | PASS |
| CI05 | A receipt from a different source subject is rejected | PASS |
| CI06 | An ordinary CI run does not modify the committed historical evidence | PASS |

The controls exercise the PRODUCTION gate module
`src/eaw/qualification/ci_gate.nim`, which the workflow reaches through
`tools/ci_gate.nim`. They do not build a second gate.
