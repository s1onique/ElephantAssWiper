# 07 — Compatibility authority (W3, closes F07 and R10)

## The model is an explicit, researched matrix

The predecessor reduced the operator version to three numeric components and
then compared them against a minimum version. Every parseable version
therefore supported the primary Lease, including the releases that the
project's own research identifies as predating the feature, and a version
that no research ever read (`1.99.0`, `2.0.0`) received positive capability
claims (R10).

The compatibility model is now a matrix of the release families that EAW
actually read:

| Family | Read from                                    |
| ------ | -------------------------------------------- |
| 1.27   | The 1.27 release notes                        |
| 1.28   | The 1.28 release notes                        |
| 1.29   | The 1.29 release notes, labels and monitoring |
| 1.30   | The 1.30 release notes and replication model  |
| 1.31   | The 1.31.0-rc1 release notes                  |

A release outside those families yields `csUnknown` for EVERY capability.
EAW may then still observe conservatively, but it never claims that a
capability is present.

## The capabilities

| Capability                        | 1.27   | 1.28   | 1.29   | 1.30   | 1.31   | Unresearched |
| --------------------------------- | ------ | ------ | ------ | ------ | ------ | ------------ |
| Native divergence detection      | Absent | Absent | Absent | Absent | Verify | Unknown      |
| Primary Lease                     | Absent | Absent | Absent | Verify | Verify | Unknown      |
| Bootstrap init container          | Absent | Absent | Absent | Absent | Verify | Unknown      |
| Bootstrap Job                     | Verify | Verify | Verify | Verify | Absent | Unknown      |
| Replica rebuild annotation        | Absent | Verify | Verify | Verify | Verify | Unknown      |

## The version parser

The parser accepts an optional `v` prefix, an optional pre-release suffix
and an optional build suffix. The required counterexamples behave as follows
(C27):

| Input        | Parsed            | Primary Lease | Divergence |
| ------------ | ----------------- | ------------- | ---------- |
| `1.27.0`     | 1.27.0            | `csUnsupported` | `csUnsupported` |
| `1.28.0`     | 1.28.0            | `csUnsupported` | `csUnsupported` |
| `1.29.0`     | 1.29.0            | `csUnsupported` | `csUnsupported` |
| `1.30.0`     | 1.30.0            | `csSupported`   | `csUnsupported` |
| `1.30.1`     | 1.30.1            | `csSupported`   | `csUnsupported` |
| `1.31.0-rc1` | 1.31.0, pre-release | `csSupported`   | `csSupported` |
| `v1.30.1`    | 1.30.1            | `csSupported`   | `csUnsupported` |
| `1.99.0`     | 1.99.0            | `csUnknown`     | `csUnknown` |
| `2.0.0`      | 2.0.0             | `csUnknown`     | `csUnknown` |
| `malformed`  | invalid           | `csUnknown`     | `csUnknown` |

## The three notions of version

| Notion      | Meaning                                                  |
| ----------- | -------------------------------------------------------- |
| Documented  | The release family EAW read in the upstream sources.       |
| Observed   | The version the operator reports through the annotation.   |
| Qualified  | The version against which the offline fixtures were verified. |

The three are never confused. The capability model is version aware: it
selects a runtime contract from the OBSERVED version. An unknown or
unresearched version yields `csUnknown` for every capability.
