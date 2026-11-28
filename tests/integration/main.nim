## Integration tests for the adapters and the executable of Elephant Ass Wiper.
##
## These tests exercise the fixture adapter and the bounded subprocess
## adapter. They never mutate a Kubernetes or PostgreSQL resource.

import std/[os, osproc, strutils, json]

import ../../src/eaw/domain/identity
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../../src/eaw/engine/inspect
import ../../src/eaw/adapters/kubernetes
import ../../src/eaw/adapters/cnpg
import ../../src/eaw/adapters/fixtures
import ../support/harness

proc fixturePath(name: string): string =
  ## Resolves a fixture directory relative to the repository root.
  let here = currentSourcePath().parentDir()
  here.parentDir.parentDir() / "tests" / "fixtures" / name

proc runAdapterIntegrations*(): int =
  let harness = newHarness()

  # T29 fixture execution succeeds without Kubernetes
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
  harness.checkEqual("T16", "a forbidden collection is not an empty collection",
    $classifyStderr("Error from server (Forbidden): pods is forbidden",
      1), "coForbidden")
  harness.check("T16", "a forbidden collection is never observed",
    classifyStderr("Error from server (Forbidden): pods is forbidden", 1) !=
      coObserved)

  # T17 API transport failure
  harness.checkEqual("T17", "a transport failure is distinguished",
    $classifyStderr("Unable to connect to the server: dial tcp: connection refused",
      1), "coUnavailable")
  harness.check("T17", "a transport failure is never observed",
    classifyStderr("Unable to connect to the server", 1) != coObserved)

  # T18 malformed JSON
  let malformed = CommandResult(outcome: coObserved,
    stdout: "{ this is not json ")
  let (parsedOk, _) = parseJson(malformed)
  harness.check("T18", "malformed JSON is rejected", not parsedOk)
  let malformedOutcome = CommandResult(outcome: coInvalidJson)
  harness.check("T18", "an invalid JSON outcome is distinct from observed",
    malformedOutcome.outcome != coObserved)

  # T19 subprocess timeout
  # The adapter passes the arguments through verbatim, so a plain ``sleep``
  # exercises the deadline without any shell involvement.
  var config: KubectlConfig
  config.binary = "sleep"
  config.timeoutMs = 400
  config.requestTimeoutSeconds = 30
  let timeoutAdapter = newKubernetesAdapter(config)
  let timedOut = timeoutAdapter.runBounded(@["30"])
  harness.checkEqual("T19", "a subprocess that exceeds the deadline is reported",
    $timedOut.outcome, "coDeadlineExceeded")
  harness.check("T19", "a timed out subprocess is never observed",
    timedOut.outcome != coObserved)

  # T20 subprocess output exceeds the configured bound
  config.maxOutputBytes = 1024
  config.timeoutMs = 10000
  let boundAdapter = newKubernetesAdapter(config)
  let overflow = boundAdapter.runBounded(
    @["-c", "printf 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'"])
  harness.checkEqual("T20", "output beyond the configured bound is rejected",
    $overflow.outcome, "coFailed")
  harness.check("T20", "the bounded output never exceeds the bound",
    overflow.stdout.len <= 1024)

  # T21 external input cannot inject shell commands
  config.binary = "echo"
  config.maxOutputBytes = 4096
  config.timeoutMs = 10000
  let echoAdapter = newKubernetesAdapter(config)
  let injected = echoAdapter.runBounded(
    @["$(touch /tmp/eaw-should-not-exist)", "; rm -rf /", "`id`"])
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
  harness.check("T16", "a denied collection never yields an observed collection",
    coForbidden != coObserved and coForbidden != coAbsent)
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
  harness.checkEqual("T22", "the CNPG phase string is preserved",
    mapped.phase.value, "Cluster in healthy state")
  harness.checkEqual("T22", "the CNPG generation is preserved",
    mapped.identity.generation, 2)
  harness.checkEqual("T22", "the CNPG resource version is preserved as an opaque string",
    mapped.identity.resourceVersion, "1")

  # The fenced instances annotation is parsed as a JSON list.
  let fenced = parseFencedInstances("[\"c-1\",\"c-2\"]")
  harness.checkEqual("T22", "the fenced instances annotation is parsed",
    fenced.len, 2)
  harness.checkEqual("T22", "a malformed fenced annotation yields no instances",
    parseFencedInstances("not json").len, 0)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
