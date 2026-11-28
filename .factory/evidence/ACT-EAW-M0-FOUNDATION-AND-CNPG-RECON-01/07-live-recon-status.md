# 07 — Live Reconnaissance Status

```
LIVE_RECON: NOT_EXECUTED
REASON: NO_AUTHORIZED_TARGET
```

This is **not** a failure of the offline source qualification.

## Why it was not executed

The ACT permits live reconnaissance **only** against an explicitly
designated Kubernetes context, and requires that the intended target and
the required read-only permissions be established first. It also forbids
iterating automatically across every kubeconfig context.

No context was designated for this ACT. The author did not name a target
cluster, and no read-only role binding was established.

The available kubeconfig on the qualification host contains production
contexts. Probing them would have been exactly the automatic iteration the
ACT forbids, against infrastructure that was never authorized for this
work.

## What was verified instead

The live **code path** was exercised and qualified. The `kubectl` adapter
is the same code in both cases; only the input differs.

### The live path runs and reports honestly

```
$ ./bin/eaw list --context lab -A
eaw: the CNPG clusters could not be collected
$ echo $?
4
```

```
$ ./bin/eaw inspect --context lab -n database postgres
eaw: the CNPG clusters could not be collected
$ echo $?
4
```

The `lab` context does not exist on this host:

```
$ kubectl --context lab get clusters.postgresql.cnpg.io -A -o json
Error in configuration: context was not found for specified context: lab
```

This is the important behaviour: a **context that does not exist** is
reported as an **unavailable observation** with exit code 4. It is not
reported as an empty cluster collection, and it is not reported as a
successful inspection with zero clusters. The distinction is enforced by
`classifyStderr` and covered by the witness T17.

### The offline path produces the same assessment

```
$ ./bin/eaw inspect --fixture tests/fixtures/healthy
```

The fixture and the live adapter feed the **identical** production
assessment function, `runInspect` in `src/eaw/engine/inspect.nim`. The
witness T22 asserts that the fixture produces the same lifecycle, verdict
and status readings as the production path, and that the assessment is
deterministic.

## What was deliberately not collected

Even had a context been designated, the following would have stayed out of
the repository, because the repository is public:

* raw production manifests;
* Pod addresses and internal hostnames;
* database contents;
* Kubernetes Secrets and kubeconfig credentials;
* S3 credentials and object-store configuration;
* unrestricted application logs;
* incident logs and raw incident symptoms.

The repository contains **only** synthetic fixtures. Every UID, node name,
Pod name and resource version in `tests/fixtures/` was generated for this
repository.

## What still has to be established before a live reconnaissance

The next ACT that performs a live reconnaissance must establish, and record:

| Item                | Required information                        |
| ------------------- | ------------------------------------------- |
| Target              | The designated context, the namespace, the cluster |
| Authorization       | Who authorized the reconnaissance and when  |
| Permissions         | The read-only role and its exact bindings   |
| Kubernetes          | The server version                          |
| CNPG operator       | The image version and digest                |
| PostgreSQL          | The operand versions                        |
| Cluster topology    | The instance counts and the lifecycle       |
| Storage             | The StorageClass and the dedicated WAL storage |
| Replication         | The slot configuration and the synchronous policy |
| Archiving           | Native Barman or the CNPG-I plugin          |
| Metrics             | The available exporter capabilities         |
| Incidents           | The sanitized symptoms and the relevant observations |

And it must produce **sanitized** evidence. The raw material stays outside
the repository.

## The effect on the verdict

The offline foundation is complete and qualified. The live reconnaissance
remains pending, because it requires an authorization that this ACT did
not have.

The exit verdict is therefore `FOUNDATION_READY_LIVE_RECON_PENDING`.
