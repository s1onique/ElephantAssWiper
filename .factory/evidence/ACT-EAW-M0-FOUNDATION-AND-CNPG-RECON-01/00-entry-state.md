# 00 — Entry State

ACT: `ACT-EAW-M0-FOUNDATION-AND-CNPG-RECON-01`

## Repository identity at entry

| Property         | Observed value                                | Expected value                           | Match |
| ---------------- | --------------------------------------------- | ---------------------------------------- | ----- |
| Remote origin    | `git@github.com:s1onique/ElephantAssWiper.git` | `s1onique/ElephantAssWiper`              | yes   |
| Default branch   | `main`                                        | `main`                                   | yes   |
| Entry HEAD       | `aa4b9266a755775824ef008856a661896c21600c`   | `aa4b9266a755775824ef008856a661896c21600c` | yes |
| Working tree     | clean                                         | clean                                    | yes   |
| Stashes          | none                                          | preserved                                | yes   |
| Worktrees        | single worktree at the repository root        | preserved                                | yes   |
| Tracked content  | `LICENSE` only                               | `LICENSE` only                           | yes   |

The repository had **not** advanced past the expected entry HEAD. No reset,
overwrite or discard of existing work was necessary or performed.

`LICENSE` (MIT, Copyright 2026 ServiceMice Lab) was preserved byte for byte.
The gate `checkLicense` asserts its presence on every run.

## Branch

```
git switch -c act/eaw-m0-foundation-01
```

Created at the entry HEAD. No history was rewritten.

## Entry state summary

The repository was empty apart from the license. There was no existing
code, no build system, no CI, no documentation and no test infrastructure.
Everything in this ACT was created from scratch.

## Authorization state at entry

| Parameter                         | Value      |
| --------------------------------- | ---------- |
| Deployment authorization          | None       |
| Kubernetes mutation authorization | None       |
| Push authorization                | None       |
| Merge authorization               | None       |

No Kubernetes or PostgreSQL resource was mutated at any point in this ACT.
