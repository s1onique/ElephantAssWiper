# 01 — The workflow contract

## The triggers

| Trigger | Purpose |
| ------- | ------- |
| A push to `main` | The continuous integration |
| A push to `act/**` | The exact-head ACT qualification |
| A pull request targeting `main` | The integration qualification |
| `workflow_dispatch` | The explicit manual requalification |

There are NO path filters. A change that is relevant to the qualification
can therefore never bypass the CI.

## The concurrency

```yaml
concurrency:
  group: eaw-ci-${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
```

An obsolete run on the same branch or pull request is cancelled. A
cancelled run is NEVER counted as qualification evidence: the aggregate
gate requires the result to be exactly `success`, and `cancelled` and
`skipped` are both a failure of the gate.

## The permissions

```yaml
permissions:
  contents: read
```

The workflow only ever reads the repository.

## The matrix

| Platform | The runner | The priority |
| -------- | ---------- | ------------ |
| `linux-amd64` | `ubuntu-24.04` | Mandatory |
| `darwin-arm64` | `macos-15` | Mandatory |
| `linux-arm64` | `ubuntu-24.04-arm` | Optional, NOT yet enabled |

The optional ARM64 platform was deliberately NOT enabled in this
amendment. The amendment states that it "should not delay M1", and an
unobserved platform is a platform whose failure semantics are unknown.
It is recorded here as the next step of the epic, not as a claim.

## The aggregate gate

```yaml
ci-gate:
  name: EAW CI Gate
  runs-on: ubuntu-24.04
  needs:
    - qualify
  if: ${{ always() }}
```

The gate runs even when the qualification failed, because it must REPORT
the failure. It requires the result of the mandatory qualification to be
exactly `success`.

The name `EAW CI Gate` is stable, so that it can later become the
required status check of the branch protection rules.

## The identity that is recorded

| Field | The source |
| ----- | ---------- |
| `EVENT_NAME` | The GitHub event |
| `GITHUB_SHA` | The GitHub event |
| `CHECKED_OUT_HEAD` | `git rev-parse HEAD` |
| `CHECKED_OUT_TREE` | `git rev-parse HEAD^{tree}` |
| `SOURCE_BRANCH` | The GitHub event |
| `PULL_REQUEST_HEAD` | The GitHub event |
| `PULL_REQUEST_BASE` | The GitHub event |
| `SUBJECT_SHA256` | The qualification receipt |

These are DISTINCT identities. In particular, a pull request runs against
the synthetic merge commit that GitHub creates, and not necessarily
against the head of the contributor branch. The workflow therefore never
publishes an ACT exit verdict against a merge commit while claiming that
the tested subject was the ACT branch head.

| Workflow type | The qualification meaning |
| -------------- | -------------------------- |
| An ACT branch push | The exact committed ACT subject |
| A pull request | The proposed integration subject |
| A main branch push | The actual integrated subject |
| A manual dispatch | The explicitly selected ref |
