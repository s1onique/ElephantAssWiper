## Command line interface for Elephant Ass Wiper.
##
## The CLI is a thin shell around the domain assessment. It parses arguments,
## invokes an adapter, and renders the result. It performs no mutation.

import std/[json, strutils, times]

import ./domain/identity
import ./domain/observation
import ./domain/lifecycle
import ./domain/assessment
import ./domain/normalization
import ./engine/inspect
import ./adapters/kubernetes
import ./adapters/fixtures

const
  Version* = "0.1.0-dev"
  SchemaVersion* = "eaw.observation/v2"

type
  ExitCode* = enum
    ecSuccess = 0
    ecInternalError = 1
    ecInvalidArguments = 2
    ecNotFound = 3
    ecObservationIncomplete = 4
    ecUnsupported = 5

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

proc instanceJson*(assessment: InstanceAssessment): JsonNode =
  ## Serialises one instance assessment.
  result = newJObject()
  result["name"] = %assessment.name
  result["role"] = %($assessment.role)
  if assessment.readinessKnown:
    result["ready"] = %assessment.ready
  else:
    result["ready"] = newJNull()
  result["fenced"] = %assessment.fenced
  result["diverged"] = %assessment.diverged
  result["node"] = %assessment.node
  result["pod_uid"] = %assessment.podUid
  result["ownership"] = %($assessment.ownedByCluster)

proc clusterJson*(assessment: ClusterAssessment): JsonNode =
  ## Serialises one cluster assessment.
  result = newJObject()
  result["namespace"] = %assessment.namespace
  result["name"] = %assessment.name
  result["cluster_uid"] = %assessment.clusterUid
  result["generation"] = %assessment.generation
  result["resource_version"] = %assessment.resourceVersion
  result["operator_version"] = %assessment.operatorVersion
  result["source"] = %($assessment.source)
  result["context"] = %assessment.contextName
  result["observed_at"] = %assessment.observedAt
  result["lifecycle"] = %($assessment.lifecycle)
  result["verdict"] = %assessment.verdict.verdictName
  result["topology_status"] = %assessment.topologyStatus.healthName
  result["replication_status"] = %assessment.replicationStatus.healthName
  result["archive_status"] = %assessment.archiveStatus.healthName
  result["evidence_complete"] = %assessment.evidenceComplete
  result["topology_evidence_complete"] = %assessment.topologyEvidenceComplete
  result["replication_evidence_complete"] = %assessment.replicationEvidenceComplete
  result["archive_evidence_complete"] = %assessment.archiveEvidenceComplete
  result["observation_complete"] = %assessment.observationComplete
  result["desired_instances"] = %assessment.desiredInstances
  result["observed_instances"] = %assessment.observedInstances
  result["ready_instances"] = %assessment.readyInstances
  result["current_primary"] = %assessment.currentPrimary
  result["target_primary"] = %assessment.targetPrimary
  var instances = newJArray()
  for inst in assessment.instances:
    instances.add(inst.instanceJson)
  result["instances"] = instances
  var findings = newJArray()
  for finding in assessment.findings:
    findings.add(%finding)
  result["findings"] = findings
  var warnings = newJArray()
  for warning in assessment.warnings:
    warnings.add(%warning)
  result["warnings"] = warnings

proc renderJson*(assessments: seq[ClusterAssessment],
                 warnings: seq[string],
                 errors: seq[string]): string =
  ## Renders the machine readable observation document.
  var root = newJObject()
  root["schema_version"] = %SchemaVersion
  root["tool_version"] = %Version
  var clusters = newJArray()
  for assessment in assessments:
    clusters.add(assessment.clusterJson)
  root["clusters"] = clusters
  var warnArray = newJArray()
  for warning in warnings:
    warnArray.add(%warning)
  root["warnings"] = warnArray
  var errArray = newJArray()
  for err in errors:
    errArray.add(%err)
  root["errors"] = errArray
  $root

proc renderHuman*(assessments: seq[ClusterAssessment],
                  warnings: seq[string],
                  errors: seq[string]): string =
  ## Renders the human readable observation report.
  var lines: seq[string] = @[]
  lines.add("Elephant Ass Wiper v" & Version)
  lines.add("")
  for assessment in assessments:
    lines.add("Cluster:      " & assessment.namespace & "/" & assessment.name)
    lines.add("Desired:      " & $assessment.desiredInstances & " instances")
    lines.add("Observed:     " & $assessment.observedInstances & " instances")
    lines.add("Ready:        " & $assessment.readyInstances & " instances")
    if assessment.currentPrimary.len > 0:
      lines.add("Primary:      " & assessment.currentPrimary)
    else:
      lines.add("Primary:      UNKNOWN")
    lines.add("Lifecycle:    " & $assessment.lifecycle)
    lines.add("")
    for inst in assessment.instances:
      lines.add(inst.name)
      lines.add("")
      let readiness =
        if not inst.readinessKnown: "UNKNOWN"
        elif inst.ready: "READY"
        else: "NOT READY"
      lines.add($inst.role & " · " & readiness)
      lines.add("")
    lines.add("Topology health:    " & assessment.topologyStatus.healthName.toUpperAscii)
    lines.add("Replication health: " & assessment.replicationStatus.healthName.toUpperAscii)
    lines.add("Archive health:     " & assessment.archiveStatus.healthName.toUpperAscii)
    lines.add("Topology evidence:  " &
      (if assessment.topologyEvidenceComplete: "COMPLETE" else: "PARTIAL"))
    lines.add("Replication evidence: " &
      (if assessment.replicationEvidenceComplete: "COMPLETE" else: "PARTIAL"))
    lines.add("Archive evidence:   " &
      (if assessment.archiveEvidenceComplete: "COMPLETE" else: "PARTIAL"))
    lines.add("Observation:        " &
      (if assessment.observationComplete: "COMPLETE" else: "PARTIAL"))
    lines.add("Verdict:            " & assessment.verdict.verdictName.toUpperAscii)
    lines.add("")
  if warnings.len > 0:
    lines.add("Findings:")
    for warning in warnings:
      lines.add("  - " & warning)
    lines.add("")
  if errors.len > 0:
    lines.add("Errors:")
    for err in errors:
      lines.add("  - " & err)
    lines.add("")
  lines.join("\n")

proc nowTimestamp*(): string =
  ## The current UTC time in RFC3339 form.
  ##
  ## The domain never reads a clock. The timestamp is captured here, at the
  ## boundary of the observation, so that a live observation always carries
  ## its acquisition time (C22).
  utc(now()).format("yyyy-MM-dd'T'HH:mm:ss'Z'")

proc collectLive*(request: InspectRequest):
                (bool, ClusterCollection, string, ExitCode) =
  ## Collects a live observation using the bounded kubectl adapter.
  ##
  ## Permission denied, a transport failure, a malformed response and an
  ## unsupported API are never interpreted as an empty collection.
  ##
  ## The namespace scope is applied consistently to every supporting
  ## collection: ``-A`` spans every namespace, an explicit namespace
  ## restricts it and the default resolves to the context namespace. The
  ## scope is never silently expanded (F03, C07, C08).
  var config: KubectlConfig
  config.contextName = request.contextName
  config.namespace = request.namespace
  config.allNamespaces = request.allNamespaces
  let adapter = newKubernetesAdapter(config)

  let (clusterOutcome, clusterNodes) = adapter.listClusters()
  case clusterOutcome
  of coObserved:
    discard
  of coForbidden:
    return (false, ClusterCollection(),
      "access to CNPG clusters was forbidden by the API server",
      ecObservationIncomplete)
  of coUnsupported:
    # An unsupported API preserves the documented exit code 5 (F11, C23).
    return (false, ClusterCollection(),
      "the CNPG cluster API is not available in this cluster",
      ecUnsupported)
  of coDeadlineExceeded:
    return (false, ClusterCollection(),
      "the collection deadline was exceeded", ecObservationIncomplete)
  of coInvalidJson:
    return (false, ClusterCollection(),
      "the API server returned a malformed response", ecObservationIncomplete)
  of coUnavailable:
    return (false, ClusterCollection(),
      "the Kubernetes API server could not be reached", ecObservationIncomplete)
  else:
    return (false, ClusterCollection(),
      "the CNPG clusters could not be collected", ecObservationIncomplete)

  var collection: ClusterCollection
  collection.source = skKubernetes
  collection.contextName = request.contextName
  collection.observedAt = nowTimestamp()

  var resources: CollectedResources
  resources.clusters = clusterNodes
  var collections: seq[ResourceCollection] = @[]
  collections.add(ResourceCollection(resource: "clusters",
    state: esObserved, items: clusterNodes.len))

  let (podOutcome, podNodes) = adapter.listNamespaced("pods")
  resources.pods = podNodes
  collections.add(ResourceCollection(resource: "pods",
    state: adapter.evidenceState(podOutcome), items: podNodes.len,
    detail: adapter.outcomeDetail(podOutcome, "pods")))

  let (pvcOutcome, pvcNodes) =
    adapter.listNamespaced("persistentvolumeclaims")
  resources.pvcs = pvcNodes
  collections.add(ResourceCollection(resource: "persistentvolumeclaims",
    state: adapter.evidenceState(pvcOutcome), items: pvcNodes.len,
    detail: adapter.outcomeDetail(pvcOutcome, "persistent volume claims")))

  let (jobOutcome, jobNodes) = adapter.listNamespaced("jobs")
  resources.jobs = jobNodes
  collections.add(ResourceCollection(resource: "jobs",
    state: adapter.evidenceState(jobOutcome), items: jobNodes.len,
    detail: adapter.outcomeDetail(jobOutcome, "jobs")))

  let (leaseOutcome, leaseNodes) = adapter.listNamespaced("leases")
  resources.leases = leaseNodes
  collections.add(ResourceCollection(resource: "leases",
    state: adapter.evidenceState(leaseOutcome), items: leaseNodes.len,
    detail: adapter.outcomeDetail(leaseOutcome, "leases")))

  collection.collections = collections

  var target: ObservationTarget
  target.namespace = request.namespace
  target.allNamespaces = request.allNamespaces
  let normalized = normalizeObservation(resources, target)
  for cluster in normalized:
    var observed = cluster
    observed.collections = collections
    collection.clusters.add(observed)

  # A supporting collection that failed is a warning with an authority, not
  # an empty collection. It is preserved in the typed outcome above.
  for entry in collections:
    if entry.state != esObserved:
      collection.warnings.add("the " & entry.resource & " collection is " &
        $entry.state & ": " & entry.detail)
  (true, collection, "", ecSuccess)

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
  if parsed.output == ofJson:
    stdout.writeLine(renderJson(outcome.assessments, outcome.warnings, outcome.errors))
  else:
    stdout.writeLine(renderHuman(outcome.assessments, outcome.warnings, outcome.errors))
  for warning in outcome.warnings:
    stderr.writeLine("eaw: " & warning)
  for err in outcome.errors:
    stderr.writeLine("eaw: " & err)
  int(outcome.state.exitCode)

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
