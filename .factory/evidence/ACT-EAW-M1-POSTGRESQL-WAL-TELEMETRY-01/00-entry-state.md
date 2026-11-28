# 00 — The entry state of the M1 ACT

## The contract

| Field | Value |
| ----- | ----- |
| `ACT_ID` | `ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01` |
| `REPOSITORY` | `s1onique/ElephantAssWiper` |
| `PREDECESSOR_BRANCH` | `act/eaw-m0-terminal-amendment-b` |
| `EXPECTED_ENTRY_HEAD` | `5bc3450a3688c20f5aa583b920054a28ddf8303c` |
| `BRANCH` | `act/eaw-m1-telemetry-01` |
| `LANGUAGE` | Nim |
| `SOURCE_LINE_LIMIT` | 500 |

## The entry verification

The entry head was verified before any work began:

```
$ git rev-parse HEAD
5bc3450a3688c20f5aa583b920054a28ddf8303c
```

The predecessor qualification receipt was read and NOT modified. The
receipt of the predecessor reported 110 mandatory obligations, 498
assertion records, 161 bound subject files and 10 recorded executable
identities, with the subject identity

```
c54c78a9b1e17d3253fa357377d6f2f51d1adfc0e7c0235dc7ded480adf59955
```

The receipt that the predecessor committed is preserved byte for byte in
`.factory/evidence/ACT-EAW-M0-FOUNDATION-CORRECTION-01/09-test-receipt.json`.
The ordinary qualification output of this ACT goes into the ignored
`build/evidence/` directory and never overwrites it.

## The toolchain of the entry

```
Nim Compiler Version 2.2.4 [MacOSX: arm64]
Compiled at 2025-04-22
git version 2.54.0
GNU Make 3.81
Darwin arm64
```

## The entry qualification

The entry state qualified cleanly before the first change:

```
$ make check
...
subject: c54c78a9b1e17d3253fa357377d6f2f51d1adfc0e7c0235dc7ded480adf59955
witnesses executed: 498 (110 distinct)
QUALIFICATION: PASS
```

## The authority of the qualification

The receipt generator owns the complete sequence: it freezes the
qualification inputs, builds every executable from them, records the
executable identities, executes every mandatory suite, validates the actual
execution records, rechecks the subject and the executable identities, and
only then publishes the receipt. The negative controls and the CI gate
import the SAME production rules, so there is exactly one implementation
of the qualification.

## The carry-over findings

The independent review of the predecessor found eight remaining findings.
The ACT made the following of them mandatory entry corrections:

| Finding | Severity | Disposition |
| ------- | -------- | ----------- |
| B01 the launch-error pipe was closed before it was read | P1 | CLOSED |
| B02 the supervisor did not supervise the runner under test | P1 | CLOSED |
| B03 the forked child left through the runtime shutdown | P1 | PARTIALLY CLOSED |
| B04 the Git subject fell back to a weaker identity | P1 | CLOSED |
| B05 the Lease freshness was recorded but not evaluated | P1 | CLOSED |
| B06 the topology health ignored the lifecycle facts | P1 | CLOSED |
| B07 some witnesses claimed more than they demonstrated | P2 | ADDRESSED WHERE THE MECHANISM WAS TOUCHED |
| B08 the historical receipt preservation was incomplete | P2 | ADDRESSED |

The findings are closed in `01-foundation-carryover.md`.
