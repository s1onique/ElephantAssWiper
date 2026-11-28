## Command line interface for Elephant Ass Wiper.
##
## The CLI is a thin shell around the domain assessment. It parses arguments,
## invokes an adapter, and renders the result. It performs no mutation.

import std/[json, strutils]

import ./domain/identity
import ./domain/observation
import ./domain/lifecycle
import ./domain/assessment
import ./engine/inspect
import ./adapters/kubernetes
import ./adapters/cnpg
import ./adapters/fixtures

const
  Version* = "0.1.0-dev"
  SchemaVersion* = "eaw.observation/v1"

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

proc usage(): string =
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
    lines.add("Evidence:           " &
      (if assessment.evidenceComplete: "COMPLETE" else: "PARTIAL"))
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

proc collectLive*(request: InspectRequest): (bool, ClusterCollection, string) =
  ## Collects a live observation using the bounded kubectl adapter.
  ##
  ## Permission denied, a transport failure, a malformed response and an
  ## unsupported API are never interpreted as an empty collection.
  var config: KubectlConfig
  config.contextName = request.contextName
  config.namespace = request.namespace
  let adapter = newKubernetesAdapter(config)

  let (clusterOutcome, clusterNodes) = adapter.listClusters()
  case clusterOutcome
  of coObserved:
    discard
  of coForbidden:
    return (false, ClusterCollection(),
      "access to CNPG clusters was forbidden by the API server")
  of coUnsupported:
    return (false, ClusterCollection(),
      "the CNPG cluster API is not available in this cluster")
  of coDeadlineExceeded:
    return (false, ClusterCollection(),
      "the collection deadline was exceeded")
  of coInvalidJson:
    return (false, ClusterCollection(),
      "the API server returned a malformed response")
  of coUnavailable:
    return (false, ClusterCollection(),
      "the Kubernetes API server could not be reached")
  else:
    return (false, ClusterCollection(),
      "the CNPG clusters could not be collected")

  var collection: ClusterCollection
  collection.source = skKubernetes
  collection.contextName = request.contextName

  let (podOutcome, podNodes) = adapter.listNamespaced("pods")
  let (pvcOutcome, pvcNodes) = adapter.listNamespaced("persistentvolumeclaims")
  let (jobOutcome, jobNodes) = adapter.listNamespaced("jobs")
  let (leaseOutcome, leaseNodes) = adapter.listNamespaced("leases")

  for node in clusterNodes:
    var cluster = node.clusterObservationFrom()
    let clusterName = cluster.identity.name
    let clusterUid = cluster.identity.clusterUid
    for podNode in podNodes:
      if podNode.labelOf(LabelCluster) != clusterName:
        continue
      var inst = podNode.instanceObservationFrom(clusterUid)
      for pvcNode in pvcNodes:
        if pvcNode.labelOf(LabelCluster) != clusterName:
          continue
        if pvcNode.labelOf(LabelInstanceName) == inst.identity.instanceName:
          inst.storage.add(StorageIdentity(
            pvcRef: pvcNode.resourceRefOf(rkPvc),
            instanceName: pvcNode.labelOf(LabelInstanceName),
            role: pvcNode.labelOf(LabelPvcRole),
            volumeName: pvcNode.strField("spec", "volumeName")))
      for jobNode in jobNodes:
        if jobNode.labelOf(LabelCluster) != clusterName:
          continue
        if jobNode.labelOf(LabelInstanceName) == inst.identity.instanceName and
           jobNode.labelOf("cnpg.io/jobRole") in
             ["initdb", "join", "pg_basebackup", "recovery"]:
          inst.bootstrapJobActive = ObservedBool(state: esObserved, value: true)
      cluster.instances.add(inst)
    for jobNode in jobNodes:
      if jobNode.labelOf(LabelCluster) != clusterName:
        continue
      if jobNode.labelOf("cnpg.io/jobRole") in
           ["initdb", "join", "pg_basebackup", "recovery"]:
        cluster.instances.add(InstanceObservation(
          identity: PodIdentity(
            instanceName: jobNode.labelOf(LabelInstanceName),
            podRef: jobNode.resourceRefOf(rkJob)),
          phase: ppPending,
          ready: ObservedBool(state: esMissing,
            detail: "bootstrap job does not report pod readiness"),
          instanceRoleLabel: Observed(state: esMissing,
            detail: "bootstrap job does not carry an instance role"),
          legacyRoleLabel: Observed(state: esMissing,
            detail: "bootstrap job does not carry a role label"),
          nodeName: Observed(state: esMissing,
            detail: "bootstrap job does not report a node"),
          ownedByCluster: Evidence(state: esObserved),
          fenced: ObservedBool(state: esObserved, value: false),
          bootstrapJobActive: ObservedBool(state: esObserved, value: true)))
    for leaseNode in leaseNodes:
      if leaseNode.labelOf(LabelCluster) == clusterName:
        cluster.leasePresent = ObservedBool(state: esObserved, value: true)
        cluster.leaseHolder = Observed(state: esObserved,
          value: leaseNode.strField("spec", "holderIdentity"))
    collection.clusters.add(cluster)

  for (outcome, label) in [(podOutcome, "pods"), (pvcOutcome, "persistent volume claims"),
                            (jobOutcome, "jobs"), (leaseOutcome, "leases")]:
    case outcome
    of coForbidden:
      collection.warnings.add("collection of " & label &
        " was forbidden; evidence is unavailable")
    of coUnsupported:
      collection.warnings.add("the " & label &
        " API is not available; evidence is unsupported")
    of coDeadlineExceeded:
      collection.warnings.add("collection of " & label &
        " exceeded the deadline; evidence is incomplete")
    of coInvalidJson:
      collection.warnings.add("collection of " & label &
        " returned a malformed response")
    of coUnavailable:
      collection.warnings.add("collection of " & label &
        " failed; the API server could not be reached")
    else:
      discard
  (true, collection, "")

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
    let (ok, loaded, err) = collectLive(request)
    if not ok:
      stderr.writeLine("eaw: " & err)
      return int(ecObservationIncomplete)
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
    let (ok, loaded, err) = collectLive(request)
    if not ok:
      stderr.writeLine("eaw: " & err)
      return int(ecObservationIncomplete)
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
