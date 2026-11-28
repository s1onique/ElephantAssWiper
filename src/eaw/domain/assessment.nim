## Assessment of a CNPG Cluster observation.
##
## Pure domain module: the verdict is a deterministic function of the
## observation. Timestamps, clocks and network state are never consulted.
##
## The assessment deliberately separates the Kubernetes topology health from
## the PostgreSQL replication and archive health. A healthy topology is never
## reported as a healthy overall status when replication telemetry is absent.

import ./identity, ./observation, ./lifecycle

type
  AssessmentVerdict* = enum
    ## The overall verdict for a cluster observation.
    avUnknown
    avHealthy
    avDegraded
    avTransitioning
    avInvestigationRequired

  HealthStatus* = enum
    ## A three-state health reading for an individual aspect.
    hsHealthy
    hsDegraded
    hsUnknown

  InstanceAssessment* = object
    ## The assessment of a single instance.
    name*: InstanceName
    role*: InstanceRole
    ready*: bool
    readinessKnown*: bool
    fenced*: bool
    diverged*: bool
    node*: string
    podUid*: string
    ownedByCluster*: EvidenceState

  ClusterAssessment* = object
    ## The complete assessment of a single cluster.
    namespace*: string
    name*: string
    clusterUid*: string
    generation*: int64
    resourceVersion*: OpaqueVersion
    operatorVersion*: string
    source*: SourceKind
    contextName*: string
    observedAt*: string
    lifecycle*: ClusterLifecycle
    verdict*: AssessmentVerdict
    topologyStatus*: HealthStatus
    replicationStatus*: HealthStatus
    archiveStatus*: HealthStatus
    topologyEvidenceComplete*: bool
      ## The Kubernetes topology evidence was completely collected.
    replicationEvidenceComplete*: bool
      ## The PostgreSQL replication evidence was completely collected.
      ## M0 collects no PostgreSQL telemetry, so this is never true.
    archiveEvidenceComplete*: bool
      ## The WAL archive evidence was completely collected.
      ## M0 collects no archive telemetry, so this is never true.
    observationComplete*: bool
      ## Every piece of evidence required for a full health assessment was
      ## collected. Without PostgreSQL telemetry this is never true (F02).
    evidenceComplete*: bool
      ## Deprecated alias of ``topologyEvidenceComplete``. Retained for the
      ## observation schema; it never implies overall completeness.
    desiredInstances*: int
    observedInstances*: int
    readyInstances*: int
    currentPrimary*: string
    targetPrimary*: string
    instances*: seq[InstanceAssessment]
    findings*: seq[string]
    warnings*: seq[string]

proc healthName*(status: HealthStatus): string =
  case status
  of hsHealthy: "healthy"
  of hsDegraded: "degraded"
  of hsUnknown: "unknown"

proc verdictName*(verdict: AssessmentVerdict): string =
  case verdict
  of avUnknown: "unknown"
  of avHealthy: "healthy"
  of avDegraded: "degraded"
  of avTransitioning: "transitioning"
  of avInvestigationRequired: "investigation_required"

proc topologyHealth*(cluster: ClusterObservation): HealthStatus =
  ## Derives the Kubernetes topology health.
  ##
  ## The topology is healthy only when the operator reported the healthy
  ## phase, the primary identity is known, every instance is present, and
  ## every instance is Ready. A missing primary identity makes the topology
  ## unknown rather than degraded, because the absence of evidence is not
  ## evidence of a fault.
  ##
  ## During an active scale operation the topology is DEGRADED: the
  ## desired instances are not all present yet. That is a known, explained
  ## shortcoming, not an unknown observation (R08).
  ##
  ## The topology health CONSUMES the lifecycle facts. A contradictory
  ## primary identity, a conflicting primary Lease, an expired Lease and an
  ## unknown bootstrap state can never yield a healthy topology: a healthy
  ## topology must not imply that the primary identity is established when
  ## the evidence contradicts it (B06).
  let lifecycle = classifyLifecycle(cluster)
  if lifecycle == clUnknown:
    # The lifecycle could not be established. The topology is therefore not
    # healthy either: the two dimensions never contradict each other (B06).
    return hsUnknown
  if not cluster.phase.isKnown:
    return hsUnknown
  if cluster.currentPrimary.state != esObserved:
    return hsUnknown
  if cluster.instances.len == 0:
    return hsUnknown
  # An instance whose ownership is not conclusive makes the topology
  # unknown: the instance count itself is not trustworthy (R08).
  for inst in cluster.instances:
    if inst.ownedByCluster.state != esObserved:
      return hsUnknown
  # A Pod in the namespace that the Cluster does not own is a
  # contradictory candidate. The instance count is therefore not
  # trustworthy either (R08).
  if cluster.foreignPods.len > 0:
    return hsUnknown
  # The primary identity must be established, not merely recorded (B06).
  #
  # A conflicting Lease, a Lease with the wrong name and an expired Lease
  # all contradict the observed primary. None of them may yield a healthy
  # topology.
  if cluster.leaseEvidence.state == esConflicting:
    return hsUnknown
  if cluster.lease.holderConflicts or cluster.lease.duplicateCandidates > 1:
    return hsUnknown
  if cluster.lease.expired.isKnown and cluster.lease.expired.value:
    return hsUnknown
  if cluster.lease.nameMatchesCluster.isKnown and
     not cluster.lease.nameMatchesCluster.value:
    return hsUnknown
  var notReady = false
  for inst in cluster.instances:
    if not inst.ready.isKnown:
      return hsUnknown
    if not inst.ready.value:
      notReady = true
  if cluster.desiredInstances.isKnown and
     cluster.desiredInstances.value != cluster.instances.len:
    # The topology is short of the desired count.
    if cluster.phase.value == PhasesHealthy:
      return hsDegraded
    if lifecycle == clScaling:
      # An active scale operation explains the shortfall, so the topology
      # is degraded rather than unknown (R08).
      return hsDegraded
    return hsUnknown
  if cluster.phase.value != PhasesHealthy:
    # The operator reports a transition. The topology is not a stable
    # healthy topology, and the transition is not a fault either.
    return hsUnknown
  if notReady:
    return hsDegraded
  hsHealthy

proc replicationHealth*(cluster: ClusterObservation): HealthStatus =
  ## Derives the PostgreSQL replication health.
  ##
  ## M0 collects no PostgreSQL-level telemetry, so the replication health is
  ## always unknown unless the operator itself reported a replication problem
  ## (for example a diverged instance, which CNPG 1.31+ reports natively).
  if cluster.divergedInstances.len > 0:
    return hsDegraded
  for inst in cluster.instances:
    if inst.instanceRoleLabel.isKnown and inst.instanceRoleLabel.value == "unhealthy":
      return hsDegraded
  hsUnknown

proc archiveHealth*(cluster: ClusterObservation): HealthStatus =
  ## Derives the WAL archive health.
  ##
  ## M0 collects no PostgreSQL-level telemetry and no archiver state, so the
  ## archive health is always unknown. It is never reported as healthy.
  hsUnknown

proc assess*(cluster: ClusterObservation): ClusterAssessment =
  ## Produces the assessment for a single cluster observation.
  let lifecycle = classifyLifecycle(cluster)
  let topology = topologyHealth(cluster)
  let replication = replicationHealth(cluster)
  let archive = archiveHealth(cluster)

  var assessment: ClusterAssessment
  assessment.namespace = cluster.identity.namespace
  assessment.name = cluster.identity.name
  assessment.clusterUid = cluster.identity.clusterUid
  assessment.generation = cluster.identity.generation
  assessment.resourceVersion = cluster.identity.resourceVersion
  assessment.operatorVersion = cluster.identity.operatorVersion
  assessment.lifecycle = lifecycle
  assessment.topologyStatus = topology
  assessment.replicationStatus = replication
  assessment.archiveStatus = archive
  assessment.desiredInstances =
    if cluster.desiredInstances.isKnown: cluster.desiredInstances.value else: 0
  assessment.observedInstances = cluster.instances.len
  assessment.readyInstances = cluster.readyInstanceCount()
  assessment.currentPrimary =
    if cluster.currentPrimary.isKnown: cluster.currentPrimary.value else: ""
  assessment.targetPrimary =
    if cluster.targetPrimary.isKnown: cluster.targetPrimary.value else: ""

  for inst in cluster.instances:
    var instAssessment: InstanceAssessment
    instAssessment.name = inst.identity.instanceName
    instAssessment.role = roleOf(cluster, inst)
    instAssessment.readinessKnown = inst.ready.isKnown
    instAssessment.ready = inst.ready.isKnown and inst.ready.value
    instAssessment.fenced =
      inst.fenced.isKnown and inst.fenced.value
    instAssessment.diverged = cluster.isDiverged(inst.identity.instanceName)
    instAssessment.node =
      if inst.nodeName.isKnown: inst.nodeName.value else: ""
    instAssessment.podUid = inst.identity.podRef.uid
    instAssessment.ownedByCluster = inst.ownedByCluster.state
    assessment.instances.add(instAssessment)

  # Evidence completeness. The topology dimension covers the Kubernetes
  # evidence that M0 actually collects. The replication and archive
  # dimensions require PostgreSQL telemetry, which M0 does not collect, so
  # they are never complete. The overall observation completeness is
  # therefore never true in M0 (F02, C21).
  var topologyComplete = cluster.identity.clusterUid.len > 0
  if not topologyComplete:
    assessment.findings.add("cluster identity (UID) was not observed")
  for inst in cluster.instances:
    if not inst.ready.isKnown:
      topologyComplete = false
      assessment.findings.add("instance " & inst.identity.instanceName &
        " has no observed readiness condition")
    if inst.ownedByCluster.state != esObserved:
      topologyComplete = false
      assessment.findings.add("instance " & inst.identity.instanceName &
        " has no conclusive ownership evidence")
  if cluster.currentPrimary.state != esObserved:
    topologyComplete = false
    if cluster.currentPrimary.state == esConflicting:
      assessment.findings.add("current primary identity is conflicting")
    elif cluster.currentPrimary.state == esMissing:
      assessment.findings.add("current primary identity is missing")
    elif cluster.currentPrimary.state == esUnobserved:
      assessment.findings.add("current primary identity was never collected")
    else:
      assessment.findings.add("current primary identity could not be collected")
  # A supporting collection that could not be performed is not an empty
  # collection: the topology evidence is incomplete.
  for entry in cluster.collections:
    if entry.state != esObserved:
      topologyComplete = false
      assessment.findings.add("the " & entry.resource & " collection is " &
        $entry.state)
  # A Pod that the Cluster does not own makes the topology evidence
  # incomplete: the instance count is not established (R08).
  for foreign in cluster.foreignPods:
    topologyComplete = false
    assessment.findings.add("the pod " & foreign &
      " is not owned by the cluster")
  assessment.topologyEvidenceComplete = topologyComplete
  assessment.replicationEvidenceComplete = false
  assessment.archiveEvidenceComplete = false
  assessment.observationComplete = false
  assessment.evidenceComplete = topologyComplete

  # Findings that reflect an unhealthy but not unknown situation.
  for inst in cluster.instances:
    if inst.ready.isKnown and not inst.ready.value:
      assessment.findings.add("instance " & inst.identity.instanceName & " is not ready")
    if cluster.isDiverged(inst.identity.instanceName):
      assessment.findings.add("instance " & inst.identity.instanceName &
        " is reported as diverged by the operator")
    if inst.fenced.isKnown and inst.fenced.value:
      assessment.findings.add("instance " & inst.identity.instanceName & " is fenced")
  if cluster.fencedInstances.len > 0:
    assessment.findings.add("cluster has fenced instances")
  for err in cluster.collectionErrors:
    assessment.warnings.add(err)

  # Verdict derivation. Unknown never becomes healthy.
  #
  # A healthy verdict requires every health dimension to be healthy and every
  # evidence dimension to be complete. Because M0 collects no PostgreSQL
  # telemetry, the overall observation completeness is never true, so the
  # healthy verdict is never reachable in M0 (F02, C21).
  assessment.verdict =
    if lifecycle == clUnknown:
      avUnknown
    elif lifecycle == clHealthy:
      if topology == hsHealthy and replication == hsHealthy and
         archive == hsHealthy and assessment.observationComplete:
        avHealthy
      else:
        avInvestigationRequired
    elif lifecycle == clHibernated:
      avTransitioning
    elif lifecycle in {clBootstrapping, clScaling, clUpdating,
                       clFailover, clSwitchover}:
      avTransitioning
    elif lifecycle == clMaintenance:
      avDegraded
    else:
      avDegraded

  # A degraded topology is always reported as degraded, never as healthy.
  if topology == hsDegraded and assessment.verdict == avHealthy:
    assessment.verdict = avDegraded
  assessment
