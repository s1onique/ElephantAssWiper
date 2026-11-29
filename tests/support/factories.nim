## Deterministic observation factories for the Elephant Ass Wiper tests.
##
## The factories build domain observations directly, without Kubernetes,
## PostgreSQL, S3 or network access.

import ../../src/eaw/domain/identity
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/compatibility
import ../../src/eaw/domain/telemetry
import ../../src/eaw/domain/acquisition_identity
import ../../src/eaw/domain/endpoint_authority

proc makeInstance*(name: string; role: string = "replica";
                   ready: bool = true; uid: string = "";
                   ownerUid: string = "uid-cluster-elephant";
                   ownedState: EvidenceState = esObserved;
                   initContainers: seq[string] = @[];
                   bootstrapJob: bool = false;
                   nodeName: string = "node-1";
                   roleState: EvidenceState = esObserved;
                   readyState: EvidenceState = esObserved;
                   bootstrapContainer: string = "";
                   bootstrapPending: bool = false;
                   deleting: bool = false;
                   podAddress: string = ""): InstanceObservation =
  ## Builds one instance observation.
  var inst: InstanceObservation
  inst.identity.instanceName = name
  inst.identity.podRef = ResourceRef(kind: rkPod, namespace: "database",
    name: name,
    uid: (if uid.len > 0: uid else: "uid-pod-" & name),
    resourceVersion: "2000", generation: 1)
  inst.identity.podAddress = podAddress
  inst.identity.ownerClusterUid = ownerUid
  inst.identity.ownerKind = "Cluster"
  inst.identity.ownerName = "elephant"
  inst.phase = if ready: ppRunning else: ppPending
  inst.ready = ObservedBool(state: readyState, value: ready)
  inst.instanceRoleLabel = Observed(state: roleState, value: role)
  inst.legacyRoleLabel = Observed(state: esMissing,
    detail: "deprecated role label was not reported")
  inst.nodeName = Observed(state: esObserved, value: nodeName)
  # The ownership carries the BOOLEAN value: an observed ownership of
  # FALSE is an observed result and never establishes the ownership
  # authority of the instance (B-R07).
  inst.ownedByCluster = ObservedBool(state: ownedState,
    value: ownedState == esObserved)
  inst.fenced = ObservedBool(state: esObserved, value: false)
  inst.initContainers = initContainers
  inst.bootstrapJobActive = ObservedBool(state: esObserved, value: bootstrapJob)
  if bootstrapContainer.len > 0:
    inst.bootstrapContainerState = Observed(state: esObserved,
      value: bootstrapContainer)
  else:
    inst.bootstrapContainerState = Observed(state: esMissing,
      detail: "no bootstrap init container was reported")
  inst.bootstrapPending = ObservedBool(state: esObserved,
    value: bootstrapPending)
  inst.bootstrapEvidence = Evidence(state: esObserved)
  inst.deleting = ObservedBool(state: esObserved, value: deleting)
  inst

proc makeCluster*(instances: seq[InstanceObservation];
                  phase: string = PhasesHealthy;
                  phaseState: EvidenceState = esObserved;
                  currentPrimary: string = "elephant-1";
                  currentPrimaryState: EvidenceState = esObserved;
                  targetPrimary: string = "";
                  targetPrimaryState: EvidenceState = esObserved;
                  desired: int = 3;
                  desiredState: EvidenceState = esObserved;
                  hibernated: bool = false;
                  fencedInstances: seq[string] = @[];
                  divergedInstances: seq[string] = @[];
                  fencingWildcard: bool = false;
                  fencingState: EvidenceState = esObserved;
                  operatorVersion: string = "1.30.2";
                  capabilities: seq[CapabilitySupport] = @[]): ClusterObservation =
  ## Builds one cluster observation.
  var cluster: ClusterObservation
  cluster.identity = ClusterIdentity(
    clusterRef: ResourceRef(kind: rkCnpgCluster, namespace: "database",
      name: "elephant", uid: "uid-cluster-elephant",
      resourceVersion: "1000", generation: 1),
    namespace: "database", name: "elephant",
    clusterUid: "uid-cluster-elephant", generation: 1,
    resourceVersion: "1000", operatorVersion: operatorVersion,
    cnpgApiVersion: "postgresql.cnpg.io/v1")
  cluster.desiredInstances = ObservedInt(state: desiredState, value: desired)
  cluster.statusInstances = ObservedInt(state: esObserved,
    value: instances.len)
  cluster.readyInstances = ObservedInt(state: esObserved,
    value: cluster.readyInstanceCount())
  cluster.phase = Observed(state: phaseState, value: phase)
  cluster.phaseReason = Observed(state: esObserved, value: "")
  cluster.currentPrimary = Observed(state: currentPrimaryState,
    value: currentPrimary)
  cluster.targetPrimary = Observed(state: targetPrimaryState,
    value: targetPrimary)
  cluster.instances = instances
  cluster.hibernated = ObservedBool(state: esObserved, value: hibernated)
  cluster.fencedInstances = fencedInstances
  cluster.divergedInstances = divergedInstances
  cluster.leasePresent = ObservedBool(state: esObserved, value: true)
  cluster.leaseHolder = Observed(state: esObserved, value: "elephant-1")
  cluster.leaseEvidence = Evidence(state: esObserved)
  cluster.fencingEvidence = Evidence(state: fencingState)
  cluster.fencingWildcard = ObservedBool(state: esObserved,
    value: fencingWildcard)
  cluster.fencedInstances = fencedInstances
  if capabilities.len > 0:
    cluster.capabilities = capabilities
  else:
    cluster.capabilities.add(capabilityForVersion(operatorVersion,
      CapabilityDivergence))
  cluster

proc establishTelemetry*(collection: var TelemetryCollection;
                         cluster: ClusterObservation) =
  ## Makes a telemetry collection ESTABLISHED.
  ##
  ## A collection that was never bounded by a second topology observation
  ## carries NO acquisition identity, and a collection whose endpoint was
  ## never established carries NO endpoint authority. Both of them are
  ## explicitly incomplete (B-R04, B-R05).
  ##
  ## The helper establishes BOTH of them, so that a witness that exercises
  ## a DIFFERENT property does not fail for an unrelated reason. The
  ## witnesses that exercise the identity and the authority establish them
  ## explicitly and never call this helper.
  collection.acquisitionIdentity = establishAcquisitionIdentity(cluster,
    cluster)
  for index in 0 ..< collection.instances.len:
    collection.instances[index].endpointAuthority = eaEndpointVerified

proc provisionalTelemetry*(collection: var TelemetryCollection;
                           cluster: ClusterObservation) =
  ## Makes a telemetry collection PROVISIONAL.
  ##
  ## The acquisition is bounded and consistent, but the endpoint
  ## association was never established. The evidence is therefore
  ## incomplete, and it never establishes an authoritative replica
  ## identity (B-R04).
  collection.acquisitionIdentity = establishAcquisitionIdentity(cluster,
    cluster)
  for index in 0 ..< collection.instances.len:
    collection.instances[index].endpointAuthority = eaProvisional
