# Amendment C — the entry state

```
ACT_ID: ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01
AMENDMENT: C
TITLE: TERMINAL_OPERATIONAL_PATH_AND_CI_CLOSURE

REPOSITORY: s1onique/ElephantAssWiper
BRANCH: act/eaw-m1-telemetry-01

EXPECTED_ENTRY_HEAD: bfe32cb8535e5fb8910e01f2499d02fb010c8ab9
```

## The entry state

The entry head was verified with `git rev-parse HEAD` at the beginning of
the amendment, and it was `bfe32cb8535e5fb8910e01f2499d02fb010c8ab9`,
exactly the expected entry head. The working tree was clean.

```
$ git rev-parse HEAD
bfe32cb8535e5fb8910e01f2499d02fb010c8ab9
$ git status --short
(empty)
```

## The preserved corrections

The accepted corrections of the predecessor reviews were NOT reopened:

* the SQL derived metric identities (F01);
* the WAL dimension denominators (F02);
* the canonical subject identity and the Git authority (F10);
* the environment carried event metadata (F11);
* the NUL framed subject manifest (F16);
* the deduplicated mandatory registry (F17);
* the explicit receipt metadata (F18);
* the minimal receipt rejection (F19).

The 156 DISTINCT mandatory obligations of the entry state are preserved.
The registry was not expanded by the amendment: the new receipt mutation
controls reuse the EXISTING CI obligations, and the transport
qualification reuses the EXISTING M131 and M139 obligations.

## The commits of the amendment

```
5e3cdaa docs(eaw): publish the Amendment C evidence and the receipt promotion target
3a12aab fix(eaw): separate the local and the aggregate receipt validation
ecbe865 feat(eaw): qualify the operational CLI path and the acquisition identity
1617d8b test(eaw): qualify the bounded transport and the TLS contract
8809df9 feat(eaw): replace the HTTP transport with libcurl and close the CI receipt bypasses
```

## The historical evidence

The committed evidence of the predecessor amendments was NOT modified.
The `make check` run writes its receipt into the ignored `build/evidence`
directory, and the promotion of the amendment receipt is an EXPLICIT act
(`make promote-receipt`).
