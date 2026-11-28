# 08 — The Amendment A exit report

```
ACT_ID: ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01
AMENDMENT: A

ENTRY_HEAD: 53f31bc6657b1fd3ee8396ff3924c8d3f07b36c7
TESTED_CODE_HEAD: 53f31bc6657b1fd3ee8396ff3924c8d3f07b36c7
FINAL_HEAD: 53f31bc6657b1fd3ee8396ff3924c8d3f07b36c7
SUBJECT_SHA256: 1dbc997b69189c02a1d415c1680ed86c76538607b950fd51fffb0ac110609b1b

CI_WORKFLOW: .github/workflows/ci.yml
CI_WORKFLOW_SHA256: b8599b4723097f0169187b40ff0cce86f7043d53de1581dba06d213cac3adc93
CI_PROVIDER: github-actions
RUNNER_PROVIDER: github-hosted

NIM_VERSION: 2.2.4
ACTION_PINS_VERIFIED: true (4 pins, each verified against its upstream repository)
TOOLCHAIN_INTEGRITY: the compiler version is verified after the installation

LOCAL_QUALIFICATION: PASS (613 assertions, 190 obligations, 6 suites)
WORKFLOW_VALIDATION: PASS (the YAML parses, every shell script parses)

REMOTE_RUN_ID: NOT_OBSERVED
REMOTE_RUN_ATTEMPT: NOT_OBSERVED
REMOTE_RUN_URL: NOT_OBSERVED
REMOTE_RUN_HEAD: NOT_OBSERVED
REMOTE_RUN_CONCLUSION: NOT_OBSERVED

LINUX_AMD64_QUALIFICATION: NOT_EXECUTED
DARWIN_ARM64_QUALIFICATION: PASS (local, darwin-arm64, Nim 2.2.4)
LINUX_ARM64_QUALIFICATION: NOT_EXECUTED (the optional platform is not enabled)

MANDATORY_OBLIGATIONS_REQUIRED: 190
MANDATORY_OBLIGATIONS_SATISFIED: 190
CROSS_PLATFORM_SUBJECT_MATCH: NOT_ESTABLISHED (no second platform ran)
ARTIFACT_INTEGRITY: the artifact layout is defined and the checksums are
  produced by the evidence step; no remote artifact was observed
AGGREGATE_CI_GATE: PASS (the gate rejects a failed, a cancelled and a
  skipped mandatory platform; this was verified locally)

PRODUCTION_CREDENTIALS_USED: false
KUBERNETES_MUTATIONS: 0
POSTGRESQL_MUTATIONS: 0
S3_MUTATIONS: 0

PUSHED: false
MERGED: false
REPOSITORY_SETTINGS_CHANGED: false

CI_VERDICT: CI_CONFIGURED_REMOTE_PENDING

BLOCKERS:
- the remote run has not been observed, because the ACT prohibits the push
  that would trigger one; the repository owner must authorise it

KNOWN_LIMITATIONS:
- no remote run has been observed, so the workflow is validated locally
  only
- the Linux AMD64 qualification is therefore not established outside the
  local macOS run
- the optional Linux ARM64 platform is not enabled; an unobserved
  platform is a platform whose failure semantics are unknown
- the GitHub reconnaissance of the amendment was not executed, because no
  authentication was available in the execution environment
- the branch protection rules are only PREPARED. They are not configured,
  because the amendment forbids mutating the repository settings
```

## The missing remote evidence

The amendment names the remote evidence files. They are NOT created,
because the corresponding observations do not exist:

| File | Why it is absent |
| ---- | ---------------- |
| `04-remote-run-metadata.json` | No remote run was observed |
| `05-linux-amd64-receipt.json` | No Linux run was observed |
| `06-darwin-arm64-receipt.json` | No remote Darwin run was observed |

A pending receipt is NEVER fabricated. The absence of these files IS the
observation.

## The authorisation that is outstanding

The only outstanding authorisation is the permission to push the ACT
branch to GitHub. The permitted operation, once granted, is limited to:

```
git push -u origin HEAD:refs/heads/act/eaw-m1-telemetry-01
```

No push to `main`, no force push, no merge, no tag creation and no release
publication.

## The security boundary

| Capability | The CI authorisation |
| ---------- | --------------------- |
| Read the repository contents | Allowed |
| Download the verified build dependencies | Allowed |
| A loopback HTTP test server | Allowed |
| Synthetic Kubernetes fixtures | Allowed |
| Upload the qualification artifacts | Allowed |
| Write to the GitHub repository | Prohibited |
| Kubernetes credentials | Prohibited |
| PostgreSQL credentials | Prohibited |
| S3 credentials | Prohibited |
| A cloud OIDC identity | Prohibited |
| Publish an image | Prohibited |
| Deploy | Prohibited |
| Production network access | Not required |
| Self-hosted runners | Prohibited |

Additional requirements that are met:

| Requirement | How it is met |
| ------------ | ------------- |
| `pull_request`, not `pull_request_target` | The workflow uses `pull_request` |
| No repository secret is exposed to the test execution | The only secret is the `GITHUB_TOKEN` of the secret scan, and the tests reach no service |
| No untrusted pull request metadata is interpolated into a shell | The metadata reaches the shell only through the `GITHUB_SHA` and the base SHA, which are hexadecimal commit identities |
| No shared infrastructure runner | The workflow uses the GitHub-hosted runners only |
| No live cluster reconnaissance | The qualification is entirely offline |
| The secret scanning requirement is preserved | The gitleaks action is retained |

## The branch protection preparation

The recommended rules are PREPARED and NOT applied:

| Rule | The recommendation |
| ---- | ------------------ |
| Direct pushes to `main` | Restricted |
| A pull request is required | Yes |
| The required CI status | `EAW CI Gate` |
| A force push to `main` | Disabled |
| Branch deletion protection | Enabled |
| Automatic merge | Disabled initially |

The rules are configured only after the actual check has been observed and
the repository owner grants the authorisation.
