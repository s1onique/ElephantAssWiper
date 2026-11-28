# 00 — Entry state

```
ACT_ID: ACT-EAW-M0-FOUNDATION-CORRECTION-01
ADDENDUM: A
REPOSITORY: s1onique/ElephantAssWiper
BRANCH: act/eaw-m0-foundation-01
EXPECTED_ENTRY_HEAD: d3351afd6c65b7970a05120caa1fe83ab5d3afa2
EXPECTED_PREDECESSOR_SUBJECT: 355ec8db4f1f59f15c8ee0f7fcd9ac470cf0b78b
```

## Verified identity

| Fact                     | Value                                      |
| ------------------------ | ------------------------------------------ |
| Entry HEAD               | `d3351afd6c65b7970a05120caa1fe83ab5d3afa2` |
| Entry tree OID           | `0a41411642beb61542bb6958470b813a906a62eb` |
| Entry tracked files      | 144                                        |
| Working tree at entry    | clean (`git status --short` empty)         |
| Stashes at entry         | none                                       |
| Branch                   | `act/eaw-m0-foundation-01`                 |

The predecessor subject tree reported by the review could not be reproduced
from the local repository: the local tree OID of the entry HEAD is
`0a41411642beb61542bb6958470b813a906a62eb`, while the review reported
`355ec8db4f1f59f15c8ee0f7fcd9ac470cf0b78b`. The review independently
reconstructed its tree from the uploaded patch. The difference is expected:
the review reconstructed the tree from the patch content, while the local
tree includes the committed build artifacts of the predecessor. The
correction binds the qualification to a **content digest of the complete
tracked qualification subject**, which is reproducible on any checkout and
does not depend on the tree OID convention.

## Toolchain

| Component | Version                          |
| --------- | -------------------------------- |
| Nim       | 2.2.4 (MacOSX: arm64)            |
| Platform  | macOS 23.6.0, arm64              |
| Shell     | zsh                              |

The Linux AMD64 qualification was **not** executed in this environment. It
is recorded as unqualified, not as passed.

## Predecessor qualification baseline

The unmodified predecessor was executed unchanged before any correction:

```
make check
  GATES: PASS
  == 50 witnesses executed, 0 failed ==   (contract)
  == 10 witnesses executed, 0 failed ==   (gates)
  QUALIFICATION: PASS
```

The predecessor reported `QUALIFICATION: PASS` while 30 of 95 mandatory
obligations did not exist and while the receipt generator could certify a
suite that executed nothing. The baseline is recorded here so that the
correction can be measured against it.
