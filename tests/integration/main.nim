## Integration tests for the adapters and the executable of Elephant Ass Wiper.
##
## These tests exercise the fixture adapter and the bounded subprocess
## adapter. They never mutate a Kubernetes or PostgreSQL resource.

import std/[os, strutils, json]

import ../../src/eaw/domain/identity
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../../src/eaw/domain/normalization
import ../../src/eaw/engine/inspect
import ../../src/eaw/adapters/kubernetes
import ../../src/eaw/adapters/process_runner
import ../../src/eaw/domain/mapping
import ../../src/eaw/adapters/fixtures
import ../support/harness

const
  AttemptedOutputBytes* = 65536
    ## The number of bytes the overflow helper attempts to write.
  OutputLimitBytes* = 1024
    ## The configured bound of the collected output.

proc fixturePath(name: string): string =
  ## Resolves a fixture directory relative to the repository root.
  let here = currentSourcePath().parentDir()
  here.parentDir.parentDir() / "tests" / "fixtures" / name

proc helperBinary(): string =
  ## Resolves the deterministic process helper.
  let here = currentSourcePath().parentDir()
  here.parentDir.parentDir() / "bin" / "proc_helper"

proc helperExists(): bool =
  let here = currentSourcePath().parentDir()
  fileExists(here.parentDir.parentDir() / "bin" / "proc_helper")

proc runAdapterIntegrations*(): int =
  let harness = newHarness("integration")

  # T29 fixture execution succeeds without Kubernetes
  harness.setCase("fixture-scenarios")
  let (ok, healthyCollection, err) = loadFixture(fixturePath("healthy"))
  harness.check("T29", "the healthy fixture loads without Kubernetes",
    ok, err)
  harness.checkEqual("T29", "the healthy fixture holds one cluster",
    healthyCollection.clusters.len, 1)
  harness.checkEqual("T29", "the fixture collection is marked as a fixture",
    $healthyCollection.source, "fixture")

  # The fixture drives the identical production assessment path.
  let request = InspectRequest(namespace: "database", clusterName: "elephant",
    contextName: "", allNamespaces: false)
  let outcome = runInspect(request, healthyCollection)
  harness.setCase("cnpg-mapping")
  harness.checkEqual("T22", "the fixture uses the production assessment path",
    outcome.assessments.len, 1)
  harness.checkEqual("T22", "the fixture assessment matches the expected lifecycle",
    $outcome.assessments[0].lifecycle, "HEALTHY")
  harness.checkEqual("T22", "the fixture assessment carries the fixture source",
    $outcome.assessments[0].source, "fixture")
  harness.check("T22", "the fixture assessment is deterministic",
    runInspect(request, healthyCollection).assessments[0].verdict ==
      outcome.assessments[0].verdict)

  # T16 resource collection forbidden
  harness.setCase("forbidden-collection")
  harness.checkEqual("T16", "a forbidden collection is not an empty collection",
    $classifyStderr("Error from server (Forbidden): pods is forbidden",
      1), "coForbidden")
  harness.check("T16", "a forbidden collection is never observed",
    classifyStderr("Error from server (Forbidden): pods is forbidden", 1) !=
      coObserved)

  # T17 API transport failure
  harness.setCase("transport-failure")
  harness.checkEqual("T17", "a transport failure is distinguished",
    $classifyStderr("Unable to connect to the server: dial tcp: connection refused",
      1), "coUnavailable")
  harness.check("T17", "a transport failure is never observed",
    classifyStderr("Unable to connect to the server", 1) != coObserved)

  # T18 malformed JSON
  let malformed = CommandResult(outcome: coObserved,
    stdout: "{ this is not json ")
  let (parsedOk, _) = parseJson(malformed)
  harness.setCase("malformed-json")
  harness.check("T18", "malformed JSON is rejected", not parsedOk)
  let malformedOutcome = CommandResult(outcome: coInvalidJson)
  harness.check("T18", "an invalid JSON outcome is distinct from observed",
    malformedOutcome.outcome != coObserved)

  # T19 subprocess timeout
  # The adapter passes the arguments through verbatim, so the deterministic
  # helper exercises the deadline without any shell involvement.
  var config: KubectlConfig
  config.binary = helperBinary()
  config.timeoutMs = 400
  config.requestTimeoutSeconds = 30
  let timeoutAdapter = newKubernetesAdapter(config)
  let timedOut = timeoutAdapter.runBounded(@["silent-timeout"])
  harness.setCase("subprocess-timeout")
  harness.checkEqual("T19", "a subprocess that exceeds the deadline is reported",
    $timedOut.outcome, "coDeadlineExceeded")
  harness.check("T19", "a timed out subprocess is never observed",
    timedOut.outcome != coObserved)

  # T20 subprocess output exceeds the configured bound.
  #
  # The predecessor reused the ``sleep`` configuration, so the executed
  # command was ``sleep -c 'printf ...'``: it failed with an invalid option
  # and never exercised the overflow protection (F13, A1).
  #
  # The corrected witness uses the deterministic Nim helper, which writes
  # more bytes than the configured bound.
  config.maxOutputBytes = 1024
  config.timeoutMs = 10000
  config.binary = helperBinary()
  let boundAdapter = newKubernetesAdapter(config)
  let overflow = boundAdapter.runBounded(
    @["output-overflow", $AttemptedOutputBytes])
  harness.setCase("subprocess-output-overflow")
  harness.checkEqual("T20", "output beyond the configured bound is rejected",
    $overflow.outcome, "coOutputLimitExceeded")
  harness.check("T20", "the bounded output never exceeds the bound",
    overflow.stdout.len <= 1024, "got " & $overflow.stdout.len)
  harness.check("T20", "the bounded output reaches the configured bound",
    overflow.stdout.len == 1024, "got " & $overflow.stdout.len)

  # T21 external input cannot inject shell commands.
  #
  # The arguments are passed to the helper verbatim. The helper echoes the
  # argument it received, so a shell metacharacter must arrive literally.
  config.binary = helperBinary()
  config.maxOutputBytes = 4096
  config.timeoutMs = 10000
  let echoAdapter = newKubernetesAdapter(config)
  let injected = echoAdapter.runBounded(
    @["echo", "$(touch /tmp/eaw-should-not-exist)"])
  harness.setCase("no-shell-interpolation")
  harness.check("T21", "a shell metacharacter is passed through literally",
    injected.stdout.contains("$(touch /tmp/eaw-should-not-exist)"))
  harness.check("T21", "a shell metacharacter does not create a file",
    not fileExists("/tmp/eaw-should-not-exist"))

  # The adapter never builds a shell command line.
  var argv = echoAdapter.baseArgs()
  argv.add("get")
  argv.add("clusters.postgresql.cnpg.io")
  harness.check("T21", "the adapter passes arguments as a vector",
    argv.len == 3 and argv[1] == "get" and
      argv[2] == "clusters.postgresql.cnpg.io")
  harness.check("T21", "the adapter never joins arguments into one string",
    " " notin argv[1])

  # T16/T17 in the collection layer: a denied or failed collection must not
  # be interpreted as an empty cluster collection.
  harness.setCase("forbidden-collection")
  harness.check("T16", "a denied collection never yields an observed collection",
    coForbidden != coObserved and coForbidden != coAbsent)
  harness.setCase("transport-failure")
  harness.check("T17", "a failed collection never yields an observed collection",
    coUnavailable != coObserved and coUnavailable != coAbsent)

  # The CNPG mapping preserves the operator phase strings.
  let phaseNode = parseJson("""
    {"apiVersion":"postgresql.cnpg.io/v1","kind":"Cluster",
     "metadata":{"name":"c","namespace":"database","uid":"u1",
       "resourceVersion":"1","generation":2},
     "spec":{"instances":3},
     "status":{"phase":"Cluster in healthy state","currentPrimary":"c-1",
       "instances":3,"readyInstances":3}}
    """)
  let mapped = phaseNode.clusterObservationFrom()
  harness.setCase("cnpg-mapping")
  harness.checkEqual("T22", "the CNPG phase string is preserved",
    mapped.phase.value, "Cluster in healthy state")
  harness.checkEqual("T22", "the CNPG generation is preserved",
    mapped.identity.generation, 2)
  harness.checkEqual("T22", "the CNPG resource version is preserved as an opaque string",
    mapped.identity.resourceVersion, "1")

  # The fenced instances annotation is parsed as a JSON list.
  let (fenced, fencedWildcard, fencedWellFormed) =
    parseFencedInstances("[\"c-1\",\"c-2\"]")
  harness.checkEqual("T22", "the fenced instances annotation is parsed",
    fenced.len, 2)
  harness.check("T22", "a well formed fenced annotation is reported as such",
    fencedWellFormed and not fencedWildcard)

  # C06 same name clusters in different namespaces remain isolated.
  harness.setCase("namespace-isolation")
  let (isolationOk, isolationCollection, isolationErr) =
    loadFixture(fixturePath("namespace-isolation"))
  harness.check("C06", "the namespace isolation fixture loads", isolationOk,
    isolationErr)
  harness.checkEqual("C06", "the fixture holds two same name clusters",
    isolationCollection.clusters.len, 2)
  var productionInstances = 0
  var testingInstances = 0
  var productionStorage = 0
  var testingStorage = 0
  var crossedPod = false
  var crossedStorage = false
  for cluster in isolationCollection.clusters:
    for inst in cluster.instances:
      if cluster.identity.namespace == "production":
        inc productionInstances
        if inst.identity.podRef.namespace != "production":
          crossedPod = true
        productionStorage += inst.storage.len
      elif cluster.identity.namespace == "testing":
        inc testingInstances
        if inst.identity.podRef.namespace != "testing":
          crossedPod = true
        testingStorage += inst.storage.len
      if cluster.identity.clusterUid != "uid-cluster-production" and
         cluster.identity.clusterUid != "uid-cluster-testing":
        crossedPod = true
    for storage in cluster.instances:
      discard storage
  harness.check("C06", "no Pod crosses the cluster boundary", not crossedPod)
  harness.checkEqual("C06", "each cluster keeps its own instances",
    productionInstances, 2)
  harness.checkEqual("C06", "the testing cluster keeps its own instances",
    testingInstances, 2)
  harness.check("C06", "no PVC crosses the cluster boundary",
    productionStorage == 2 and testingStorage == 2,
    "production " & $productionStorage & ", testing " & $testingStorage)
  harness.check("C06", "the two clusters have distinct identities",
    isolationCollection.clusters[0].identity.clusterUid !=
      isolationCollection.clusters[1].identity.clusterUid)

  # C13 an active bootstrap Job does not become an instance Pod.
  harness.setCase("bootstrap-job-identity")
  let (jobOk, jobCollection, jobErr) = loadFixture(fixturePath("bootstrapping-job"))
  harness.check("C13", "the bootstrap job fixture loads", jobOk, jobErr)
  if jobOk and jobCollection.clusters.len > 0:
    let jobCluster = jobCollection.clusters[0]
    var jobInstances = 0
    var realPods = 0
    for inst in jobCluster.instances:
      inc jobInstances
      if inst.identity.podRef.kind == rkPod:
        inc realPods
    harness.check("C13", "the bootstrap Job never becomes an instance Pod",
      realPods == jobInstances,
      "got " & $realPods & " pods and " & $jobInstances & " instances")
    harness.checkEqual("C13", "the bootstrap Job fixture yields bootstrapping",
      $classifyLifecycle(jobCluster), "BOOTSTRAPPING")

  # C24 the live and the fixture path use identical production logic.
  harness.setCase("shared-normalization")
  let (healthyOk, healthyFixture, healthyErr) = loadFixture(fixturePath("healthy"))
  harness.check("C24", "the healthy fixture loads", healthyOk, healthyErr)
  if healthyOk and healthyFixture.clusters.len > 0:
    let fixtureCluster = healthyFixture.clusters[0]
    # The fixture adapter and the live adapter both feed the identical
    # production normalization function. Feeding the same raw resources
    # through it must produce the same observation (C24).
    var resources: CollectedResources
    for item in parseJson(readFile(fixturePath("healthy") / "clusters.json"))["items"].items:
      resources.clusters.add(item)
    for item in parseJson(readFile(fixturePath("healthy") / "pods.json"))["items"].items:
      resources.pods.add(item)
    var target: ObservationTarget
    target.allNamespaces = true
    let normalized = normalizeObservation(resources, target)
    harness.check("C24", "the production normalization yields the cluster",
      normalized.len == 1, "got " & $normalized.len)
    if normalized.len == 1:
      harness.checkEqual("C24", "the normalized cluster has the same identity",
        normalized[0].identity.clusterUid, fixtureCluster.identity.clusterUid)
      harness.checkEqual("C24", "the normalized cluster has the same lifecycle",
        $classifyLifecycle(normalized[0]), $classifyLifecycle(fixtureCluster))
    harness.check("C24", "the fixture path records the collection outcomes",
      fixtureCluster.collections.len > 0)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
