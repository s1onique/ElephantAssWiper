## Command line interface for Elephant Ass Wiper.
##
## The CLI is a thin shell around the domain assessment. It parses arguments,
## invokes an adapter, and renders the result. It performs no mutation.
##
## The rendering of the documents lives in the rendering module, so that
## this module stays within the source length limit (ENG-03).

import std/strutils

import ./domain/identity
import ./domain/observation
import ./domain/assessment
import ./domain/telemetry
import ./domain/telemetry_assessment
import ./domain/acquisition_identity
import ./cli_diagnostic
import ./cli_render

export Version, SchemaVersion
import ./collection
import ./engine/inspect
import ./adapters/fixtures
import ./adapters/metrics_fixture
import ./adapters/metrics_http
import ./adapters/metrics_endpoint_config
import ./adapters/endpoint_binding
import ./adapters/telemetry_finalize

proc observedClusterConfiguration*(cluster: ClusterObservation):
                                   ClusterConfiguration =
  ## The observed configuration of a cluster, in the form that the
  ## acquisition consumes.
  ##
  ## The archive backend and the managed slot prefix are derived from the
  ## OBSERVED specification. A cluster whose configuration was not observed
  ## yields an UNKNOWN backend, and an unknown backend carries no
  ## authority (B-R11, B-R14).
  result.archiveBackendName = cluster.configuration.archiveBackendName
  result.managedSlotPrefix = cluster.configuration.managedSlotPrefix
  result.observed = cluster.configuration.observed
  result.detail = cluster.configuration.detail

type
  OutputFormat* = enum
    ofHuman
    ofJson

  ParsedArgs* = object
    ## The parsed command line.
    command*: string
    contextName*: string
    namespace*: string
    clusterName*: string
    allNamespaces*: bool
    fixturePath*: string
    telemetryPath*: string
      ## The directory of an offline telemetry fixture. When it is empty, no
      ## PostgreSQL telemetry is collected.
    metricsConfigPath*: string
      ## The file that declares the HTTP endpoints of the instance
      ## exporters. When it is empty, no HTTP acquisition is performed.
    output*: OutputFormat
    helpRequested*: bool
    versionRequested*: bool

proc usage*(): string =
  ## The human readable usage text.
  """
  Elephant Ass Wiper v""" & Version & """

  Automated hygiene for CloudNativePG.

  Usage:
    eaw version                     Show the build identity and schema version
    eaw list [options]              Discover CNPG clusters
    eaw inspect [options] NAME      Collect and classify a cluster observation
    eaw --help                      Show this help

  Options:
  -A, --all-namespaces            Search in every namespace
  -n, --namespace NAME            Namespace to search in
  -c, --context NAME              Kubernetes context to use
      --fixture PATH              Read the observation from an offline fixture
      --telemetry PATH            Read the PostgreSQL telemetry from a fixture
      --metrics-config PATH       Read the metrics endpoints from a config file
      --output FORMAT             Output format: human (default) or json

  Exit codes:
    0  the requested operation completed with sufficient evidence
    1  unexpected internal error
    2  invalid CLI arguments
    3  resource not found
    4  observation incomplete or unavailable
    5  unsupported compatibility contract

  EAW is read-only. It never mutates a Kubernetes or PostgreSQL resource.
  """

proc parseArgs*(argv: seq[string]): (bool, ParsedArgs) =
  ## Parses the command line arguments.
  var parsed: ParsedArgs
  parsed.output = ofHuman
  parsed.command = ""
  var i = 0
  while i < argv.len:
    let arg = argv[i]
    case arg
    of "--help", "-h":
      parsed.helpRequested = true
    of "--version":
      parsed.versionRequested = true
    of "-A", "--all-namespaces":
      parsed.allNamespaces = true
    of "-n", "--namespace":
      i += 1
      if i >= argv.len:
        return (false, parsed)
      parsed.namespace = argv[i]
    of "-c", "--context":
      i += 1
      if i >= argv.len:
        return (false, parsed)
      parsed.contextName = argv[i]
    of "--fixture":
      i += 1
      if i >= argv.len:
        return (false, parsed)
      parsed.fixturePath = argv[i]
    of "--telemetry":
      i += 1
      if i >= argv.len:
        return (false, parsed)
      parsed.telemetryPath = argv[i]
    of "--metrics-config":
      i += 1
      if i >= argv.len:
        return (false, parsed)
      parsed.metricsConfigPath = argv[i]
    of "--output":
      i += 1
      if i >= argv.len:
        return (false, parsed)
      let value = argv[i].toLowerAscii
      case value
      of "human", "text": parsed.output = ofHuman
      of "json": parsed.output = ofJson
      else: return (false, parsed)
    of "--output=json":
      parsed.output = ofJson
    of "--output=human":
      parsed.output = ofHuman
    else:
      if arg.startsWith("-"):
        return (false, parsed)
      if parsed.command.len == 0:
        parsed.command = arg
      elif parsed.clusterName.len == 0:
        parsed.clusterName = arg
      else:
        return (false, parsed)
    i += 1
  (true, parsed)

proc observedPodAddresses(cluster: ClusterObservation): seq[(string, string)] =
  ## The OBSERVED Pod addresses of a cluster, as (instanceName, address).
  ##
  ## The addresses are the evidence that ties an HTTP PEER to a specific
  ## Pod. An instance whose address was not observed contributes no
  ## entry, and its endpoint can therefore never reach the peer verified
  ## authority (B-R04).
  for observed in cluster.instances:
    if observed.identity.podAddress.len == 0:
      continue
    result.add((observed.identity.instanceName, observed.identity.podAddress))

proc observedCurrentPrimary(cluster: ClusterObservation): string =
  ## The CURRENT PRIMARY of the observed topology.
  ##
  ## The name is returned only when the topology actually established it.
  ## A primary that was not observed is an EMPTY name, and it is never
  ## replaced with a default (D-R03).
  if cluster.currentPrimary.isKnown and cluster.currentPrimary.value.len > 0:
    return cluster.currentPrimary.value
  ""

proc runList*(parsed: ParsedArgs): int =
  ## Implements ``eaw list``.
  var request: InspectRequest
  request.contextName = parsed.contextName
  request.namespace = parsed.namespace
  request.allNamespaces = parsed.allNamespaces

  var collection: ClusterCollection
  if parsed.fixturePath.len > 0:
    let (ok, loaded, err) = loadFixture(parsed.fixturePath)
    if not ok:
      stderr.writeLine("eaw: " & err)
      return int(ecInvalidArguments)
    collection = loaded
  else:
    let (ok, loaded, err, code) = collectLive(request)
    if not ok:
      stderr.writeLine("eaw: " & err)
      return int(code)
    collection = loaded

  var assessments: seq[ClusterAssessment] = @[]
  for cluster in collection.clusters:
    if parsed.namespace.len > 0 and
       cluster.identity.namespace != parsed.namespace:
      continue
    var assessment = assess(cluster)
    assessment.source = collection.source
    assessment.contextName = collection.contextName
    assessment.observedAt = collection.observedAt
    assessments.add(assessment)

  if parsed.output == ofJson:
    stdout.writeLine(renderJson(assessments, collection.warnings, @[]))
  else:
    stdout.writeLine(renderHuman(assessments, collection.warnings, @[]))
  if assessments.len == 0:
    return int(ecNotFound)
  # A supporting collection that failed makes the listing incomplete. The
  # command must not report success while its evidence is partial (F11).
  for assessment in assessments:
    if not assessment.topologyEvidenceComplete:
      return int(ecObservationIncomplete)
  int(ecSuccess)

proc runInspect*(parsed: ParsedArgs): int =
  ## Implements ``eaw inspect``.
  if parsed.clusterName.len == 0 and parsed.fixturePath.len == 0:
    stderr.writeLine("eaw: inspect requires a cluster name")
    return int(ecInvalidArguments)
  var request: InspectRequest
  request.contextName = parsed.contextName
  request.namespace = parsed.namespace
  request.clusterName = parsed.clusterName

  var collection: ClusterCollection
  if parsed.fixturePath.len > 0:
    let (ok, loaded, err) = loadFixture(parsed.fixturePath)
    if not ok:
      stderr.writeLine("eaw: " & err)
      return int(ecInvalidArguments)
    collection = loaded
  else:
    let (ok, loaded, err, code) = collectLive(request)
    if not ok:
      stderr.writeLine("eaw: " & err)
      return int(code)
    collection = loaded

  let outcome = runInspect(request, collection)

  # The PostgreSQL telemetry. It is OPTIONAL: without it, the assessment
  # reports the PostgreSQL dimensions as unknown, exactly as M0 did.
  var diagnostics: seq[DiagnosticAssessment] = @[]
  var telemetryProblems: seq[string] = @[]
  if parsed.telemetryPath.len > 0:
    for cluster in collection.clusters:
      if parsed.clusterName.len > 0 and
         cluster.identity.name != parsed.clusterName:
        continue
      let (ok, telemetry, err) = loadTelemetryFixture(parsed.telemetryPath,
        cluster, collection.observedAt,
        "collection-" & cluster.identity.clusterUid)
      if not ok:
        stderr.writeLine("eaw: " & err)
        return int(ecInvalidArguments)
      diagnostics.add(assessTelemetry(cluster, telemetry))
      for problem in telemetry.collectionErrors:
        stderr.writeLine("eaw: " & problem)

  # The HTTP acquisition of the metrics. It is the OPERATIONAL path: the
  # endpoints are explicitly configured, and the acquired exposition feeds
  # the SAME production collector and the SAME production assessment as
  # the offline fixture path (M1-F03, W2).
  if parsed.metricsConfigPath.len > 0:
    let (declarations, configProblems) =
      metricsEndpointDeclarations(parsed.metricsConfigPath)
    for problem in configProblems:
      stderr.writeLine("eaw: " & problem)
      telemetryProblems.add problem
    if configProblems.len > 0:
      # A malformed configuration is not an empty acquisition (W3).
      return int(ecInvalidArguments)
    for cluster in collection.clusters:
      if parsed.clusterName.len > 0 and
         cluster.identity.name != parsed.clusterName:
        continue
      # Every endpoint is bound to an OBSERVED instance of the topology.
      # The binding is STRUCTURED: the declaration names the instance, and
      # the binding establishes the Pod identity against the observed
      # topology. An endpoint that cannot be verified produces provisional
      # evidence only (B-R06, B-R07).
      let (bindings, bindingProblems) = bindEndpoints(declarations, cluster)
      for problem in bindingProblems:
        stderr.writeLine("eaw: " & problem)
        telemetryProblems.add problem
      if bindings.len == 0:
        let problem = "no metrics endpoint is bound to an observed instance"
        stderr.writeLine("eaw: " & problem)
        telemetryProblems.add problem
        continue
      var (telemetry, problems) = acquireTelemetryOverHttp(bindings,
        cluster.identity.clusterUid, collection.observedAt,
        "collection-" & cluster.identity.clusterUid,
        observedClusterConfiguration(cluster),
        observedPodAddresses(cluster),
        observedCurrentPrimary(cluster))
      for problem in problems:
        stderr.writeLine("eaw: " & problem)
        telemetryProblems.add problem
      # The topology is observed AGAIN, so that the acquisition is bounded
      # by a BEFORE and an AFTER observation. A Pod that was replaced, or
      # a primary that moved, during the acquisition is detected (B-R06).
      #
      # The SECOND observation uses the SAME provider as the first one. The
      # predecessor always invoked the LIVE collector here, so a fixture
      # backed invocation reached Kubernetes while it was supposed to stay
      # offline (B-R06).
      var afterFound = false
      if parsed.fixturePath.len > 0:
        # The FIXTURE provider. The second observation reads the SAME
        # fixture, and it never reaches Kubernetes (B-R06).
        let (ok, afterCollection, err) = loadFixture(parsed.fixturePath)
        if not ok:
          stderr.writeLine("eaw: the topology could not be observed again: " &
            err)
          telemetryProblems.add err
          telemetry.acquisitionIdentity =
            unavailableAcquisitionIdentity(cluster)
        else:
          for observed in afterCollection.clusters:
            if observed.identity.name != cluster.identity.name:
              continue
            afterFound = true
            telemetry.acquisitionIdentity = establishAcquisitionIdentity(
              cluster, observed)
      else:
        # The LIVE provider. The second observation reaches Kubernetes
        # exactly like the first one did.
        let (afterOk, afterCollection, afterErr, afterCode) =
          collectLive(request)
        if not afterOk:
          stderr.writeLine("eaw: the topology could not be observed again: " &
            afterErr)
          telemetryProblems.add afterErr
          telemetry.acquisitionIdentity =
            unavailableAcquisitionIdentity(cluster)
        else:
          for observed in afterCollection.clusters:
            if observed.identity.name != cluster.identity.name:
              continue
            afterFound = true
            telemetry.acquisitionIdentity = establishAcquisitionIdentity(
              cluster, observed)
      if not afterFound:
        # The cluster DISAPPEARED between the two observations. The
        # acquisition is UNAVAILABLE, never established (B-R05).
        #
        # The test is POSITIVE: the absence of the cluster is established
        # by the fact that it was not found. The predecessor compared the
        # validity against ``avUnobserved``, and a default constructed
        # identity was therefore mistaken for an established one, so the
        # condition was never true (D-R01).
        telemetry.acquisitionIdentity = unavailableAcquisitionIdentity(cluster)
      diagnostics.add(assessTelemetry(cluster, telemetry))

  if parsed.output == ofJson:
    # The machine readable output is ONE document. The predecessor wrote
    # the observation document and then a SEPARATE document per diagnostic
    # assessment, so the output could not be parsed as one JSON document
    # (M1-F13).
    stdout.writeLine(renderJson(outcome.assessments, outcome.warnings,
      outcome.errors, diagnostics))
  else:
    stdout.writeLine(renderHuman(outcome.assessments, outcome.warnings,
      outcome.errors))
    for diagnostic in diagnostics:
      stdout.writeLine(renderDiagnosticHuman(diagnostic))
  for warning in outcome.warnings:
    stderr.writeLine("eaw: " & warning)
  for err in outcome.errors:
    stderr.writeLine("eaw: " & err)
  for problem in telemetryProblems:
    stderr.writeLine("eaw: " & problem)

  # A diagnostic acquisition failure PARTICIPATES in the exit code. The
  # command must not report success while its evidence is partial
  # (M1-F13).
  var exitCode = int(outcome.state.exitCode)
  if exitCode == int(ecSuccess):
    for diagnostic in diagnostics:
      if not diagnostic.telemetryComplete:
        exitCode = int(ecObservationIncomplete)
    if telemetryProblems.len > 0:
      exitCode = int(ecObservationIncomplete)
  exitCode

proc main*(argv: seq[string]): int =
  ## The CLI entry point.
  let (ok, parsed) = parseArgs(argv)
  if not ok:
    stderr.writeLine("eaw: invalid arguments")
    stderr.writeLine(usage())
    return int(ecInvalidArguments)
  if parsed.helpRequested or (parsed.command.len == 0 and not parsed.versionRequested):
    stdout.writeLine(usage())
    return int(ecSuccess)
  if parsed.versionRequested or parsed.command == "version":
    stdout.writeLine("Elephant Ass Wiper v" & Version)
    stdout.writeLine("schema-version: " & SchemaVersion)
    return int(ecSuccess)
  case parsed.command
  of "list":
    runList(parsed)
  of "inspect":
    runInspect(parsed)
  else:
    stderr.writeLine("eaw: unknown command '" & parsed.command & "'")
    stderr.writeLine(usage())
    int(ecInvalidArguments)
