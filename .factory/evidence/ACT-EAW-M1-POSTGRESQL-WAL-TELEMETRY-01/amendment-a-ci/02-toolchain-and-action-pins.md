# 02 — The toolchain and the action pins

## The pinned toolchain

| Component | The version | The source |
| --------- | ----------- | --------- |
| Nim | 2.2.4 | `jiro4989/setup-nim-action`, pinned to a commit SHA |
| Nimble | The version that the action installs | The same action |
| The C compiler | The version of the runner image | Recorded at execution time |
| Git | The version of the runner image | Recorded at execution time |
| Make | The version of the runner image | Recorded at execution time |
| The libc | The version of the runner image | Recorded on Linux |

The compiler baseline stays at 2.2.4, which is the baseline that the
predecessor established. Upgrading the compiler is a separate, controlled
change.

## The action pins

Every action is pinned to a full, immutable commit SHA. Each pin was
VERIFIED against its intended upstream repository, by reading the Git
reference of the tagged release.

| Action | The pinned commit SHA | The tag | The upstream repository |
| ------ | --------------------- | ----- | ---------------------- |
| `actions/checkout` | `11bd71901bbe5b1630ceea73d27597364c9af683` | `v4.2.2` | `actions/checkout` |
| `jiro4989/setup-nim-action` | `5b76838c265084ddc64a185f493eeadb5e6c46d9` | `v1.4.0` | `jiro4989/setup-nim-action` |
| `gitleaks/gitleaks-action` | `e6dab246340401bf53eec993b8f05aebe80ac636` | `v2.3.4` | `gitleaks/gitleaks-action` |
| `actions/upload-artifact` | `ea165f8d65b6e75b540449e92b4886f43607fa02` | `v4` | `actions/upload-artifact` |

No action is referenced by a tag or a branch. A tag can be moved; a commit
SHA cannot.

## The installation procedure

The toolchain is installed by the pinned setup action, which downloads the
official Nim release distribution for the platform. The workflow therefore
never pipes a download into a shell, and it never installs an unverified
compiler.

The compiler version is VERIFIED after the installation:

```sh
nim --version | head -n 1 | grep -q 'Nim Compiler Version 2.2.4'
```

A silently substituted compiler therefore fails the qualification.

## The cache

No compilation cache is introduced. The ACT states that EAW is small
enough that clean builds are preferable, and that a cache may be
introduced later if a measured CI duration justifies it. A cache that is
never measured is a cache whose staleness is never measured either.

## The platform verification

The runner label is NEVER trusted on its own. The workflow reads the
ACTUAL platform at execution time:

```sh
uname -s
uname -m
```

and compares it with the expected platform of the matrix entry. A
mismatch is a FAILED qualification, never an informational warning.

| Matrix platform | The expected operating system | The expected architecture |
| --------------- | ----------------------------- | ------------------------ |
| `linux-amd64` | Linux | `x86_64` |
| `darwin-arm64` | Darwin | `arm64` |
| `linux-arm64` | Linux | `arm64` |

The libc version is recorded on Linux, and `sw_vers` is recorded on macOS.
