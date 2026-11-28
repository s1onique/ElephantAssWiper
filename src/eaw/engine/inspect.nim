## Inspection engine for Elephant Ass Wiper.
##
## The engine is the imperative shell: it invokes an adapter, feeds the
## result into the pure domain assessment, and renders the outcome.
## It never mutates any resource.

import ../domain/identity
import ../domain/observation
import ../domain/assessment

type
  InspectRequest* = object
    ## Everything the engine needs to perform an inspection.
    namespace*: string
    clusterName*: string
    contextName*: string
    allNamespaces*: bool

  InspectOutcome* = enum
    ## The overall outcome of an inspection.
    ioCompleted
      ## The inspection completed with sufficient evidence.
    ioPartial
      ## The inspection completed but some evidence was missing.
    ioNotFound
      ## The requested cluster does not exist.
    ioUnavailable
      ## The observation could not be collected.
    ioUnsupported
      ## The deployed contract does not support the requested operation.

  InspectionResult* = object
    ## The result of an inspection.
    state*: InspectOutcome
    assessments*: seq[ClusterAssessment]
    warnings*: seq[string]
    errors*: seq[string]

proc exitCode*(outcome: InspectOutcome): int =
  ## Maps an inspection outcome onto the documented exit-code contract.
  case outcome
  of ioCompleted: 0
  of ioPartial: 4
  of ioNotFound: 3
  of ioUnavailable: 4
  of ioUnsupported: 5

proc hasIncompleteEvidence*(assessments: seq[ClusterAssessment]): bool =
  ## True when at least one assessment lacks complete evidence.
  for assessment in assessments:
    if not assessment.evidenceComplete:
      return true
    if assessment.verdict == avUnknown or
       assessment.verdict == avInvestigationRequired:
      return true
  false

proc runInspect*(request: InspectRequest,
                 collection: ClusterCollection): InspectionResult =
  ## Assesses a collected set of clusters.
  ##
  ## The very same code path is used for live Kubernetes observations and
  ## for offline fixtures.
  var outcome: InspectionResult
  outcome.state = ioCompleted
  for warning in collection.warnings:
    outcome.warnings.add(warning)

  var matched = false
  for cluster in collection.clusters:
    let nameMatches =
      request.clusterName.len == 0 or cluster.identity.name == request.clusterName
    let nsMatches =
      request.namespace.len == 0 or
      cluster.identity.namespace == request.namespace
    if not (nameMatches and nsMatches):
      continue
    matched = true
    var assessment = assess(cluster)
    assessment.source = collection.source
    assessment.contextName = collection.contextName
    assessment.observedAt = collection.observedAt
    outcome.assessments.add(assessment)

  if request.clusterName.len > 0 and not matched:
    outcome.state = ioNotFound
    outcome.errors.add("cluster " & request.namespace & "/" &
      request.clusterName & " was not found")
    return outcome

  if outcome.assessments.len == 0:
    outcome.state = ioNotFound
    outcome.errors.add("no matching CNPG cluster was observed")
    return outcome

  for assessment in outcome.assessments:
    for warning in assessment.warnings:
      outcome.warnings.add(warning)
    for finding in assessment.findings:
      outcome.warnings.add(finding)

  if hasIncompleteEvidence(outcome.assessments):
    outcome.state = ioPartial
  outcome
