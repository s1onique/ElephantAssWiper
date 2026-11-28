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
import ./cli_diagnostic
import ./cli_render

export Version, SchemaVersion
import ./collection
import ./engine/inspect
import ./adapters/fixtures
import ./adapters/metrics_fixture
import ./adapters/metrics_http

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
        cluster.identity.clusterUid, collection.observedAt,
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
    let (configs, configProblems) = metricsEndpointConfig(parsed.metricsConfigPath)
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
      # An endpoint that cannot be bound is not acquired: an unbound
      # endpoint cannot establish which instance its exposition describes
      # (W3).
      var bindings: seq[EndpointBinding] = @[]
      for config in configs:
        var bound = false
        for observed in cluster.instances:
          if observed.identity.podRef.name.len == 0:
            continue
          # The endpoint URL carries the instance name in its host part,
          # and the configuration binds it explicitly.
          let instanceName = if config.url.contains("://"):
            let afterScheme = config.url.split("://", maxsplit = 1)[1]
            let host = afterScheme.split("/", maxsplit = 1)[0]
            let hostWithoutPort = host.split(":", maxsplit = 1)[0]
            hostWithoutPort
          else: ""
          if instanceName == observed.identity.instanceName:
            bindings.add(EndpointBinding(config: config,
              instanceName: observed.identity.instanceName,
              podUid: observed.identity.podRef.uid))
            bound = true
            break
        if not bound:
          let problem = "the metrics endpoint " & sanitizedUrl(config.url) &
            " does not belong to an observed instance"
          stderr.writeLine("eaw: " & problem)
          telemetryProblems.add problem
      if bindings.len == 0:
        let problem = "no metrics endpoint belongs to an observed instance"
        stderr.writeLine("eaw: " & problem)
        telemetryProblems.add problem
        continue
      let (telemetry, problems) = acquireTelemetryOverHttp(bindings,
        cluster.identity.clusterUid, collection.observedAt,
        "collection-" & cluster.identity.clusterUid)
      for problem in problems:
        stderr.writeLine("eaw: " & problem)
        telemetryProblems.add problem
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
