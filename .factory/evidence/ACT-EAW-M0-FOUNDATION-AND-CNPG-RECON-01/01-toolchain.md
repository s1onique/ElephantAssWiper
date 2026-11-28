# 01 — Toolchain

## Observed versions at entry

```
$ nim --version
Nim Compiler Version 2.2.4 [MacOSX: arm64]
Compiled at: 2025-04-22
Copyright (c) 2006-2025 by Andreas Rumpf
active boot switches: -d:release

$ nimble --version
nimble v0.20.1 compiled at 1980-01-01 00:00:00
git hash: v0.20.1

$ kubectl version --client
Client Version: v1.36.3
Kustomize Version: v5.8.1
```

## Pinned compiler version

The CI workflow pins the compiler to **Nim 2.2.4** and asserts it:

```yaml
- name: Verify the toolchain
  run: |
    nim --version
    nim --version | head -n 1 | grep -q 'Nim Compiler Version 2.2.4'
```

`eaw.nimble` declares `requires "nim >= 2.0.0"`. The floor is 2.0.0; the
*tested* version is 2.2.4 and that is what CI pins.

## Host notes

The qualification was executed on macOS (arm64) with a Nix-provided Nim
2.2.4. The Nimble installation was not writable at its default location, so
`NIMBLE_DIR` was pointed at a scratch directory for the version query only.
The build itself uses `nim` directly and requires no Nimble dependency
resolution, because EAW has **no external Nim dependencies**.

The CI workflow runs on `ubuntu-24.04` (Linux AMD64).

## Build environment

The Nim build cache is redirected into the repository-local `.nimcache/`
directory, which is git-ignored. The default `~/.cache/nim` location is not
writable in every environment, and a build that depends on a writable home
directory is not reproducible.

```make
NIMCACHE_DIR ?= $(CURDIR)/.nimcache
```

## Dependencies

| Dependency | Version | License | Justification                        |
| ---------- | ------- | ------- | ------------------------------------ |
| Nim        | 2.2.4   | MIT     | The implementation language (ENG-01)  |

There are **no** external Nim packages. Everything EAW uses is in the Nim
standard library: `std/os`, `std/osproc`, `std/json`, `std/strutils`,
`std/tables`, `std/options`, `std/streams`, `std/times` and `std/dirs`.

This satisfies ENG-02 and the dependency rule of the ACT: no external
dependency needs a justification, a pin or a license review, because there
is none.
