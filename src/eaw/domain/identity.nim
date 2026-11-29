## Identity primitives for Elephant Ass Wiper.
##
## This module is part of the pure functional core. It must not import
## Kubernetes adapters, read files, query clocks or access the network.
##
## Kubernetes resource versions are opaque strings. They are never parsed as
## integers and never interpreted as timestamps.

type
  OpaqueVersion* = string
    ## An opaque Kubernetes resource version. Compared for equality only.

  InstanceName* = string
    ## The CNPG instance name, e.g. ``elephant-1``. Not sufficient identity.

  ResourceKind* = enum
    rkUnknown
    rkCnpgCluster
    rkPod
    rkPvc
    rkJob
    rkEvent
    rkLease
    rkBackup

  ResourceRef* = object
    ## Identity of a single observed Kubernetes resource.
    kind*: ResourceKind
    namespace*: string
    name*: string
    uid*: string
      ## Kubernetes UID. Empty when the collector did not report one.
    resourceVersion*: OpaqueVersion
      ## Opaque resource version string. Empty when not reported.
    generation*: int64
      ## Observed ``metadata.generation``. 0 when not reported.

  ClusterIdentity* = object
    ## Identity of the CNPG ``Cluster`` resource backing an observation.
    clusterRef*: ResourceRef
    namespace*: string
    name*: string
    clusterUid*: string
    generation*: int64
    resourceVersion*: OpaqueVersion
    operatorVersion*: string
      ## ``cnpg.io/operatorVersion`` annotation, when present.
    cnpgApiVersion*: string
      ## e.g. ``postgresql.cnpg.io/v1``.

  PodIdentity* = object
    ## Identity of an instance Pod.
    podRef*: ResourceRef
    instanceName*: InstanceName
    nodeName*: string
    podAddress*: string
      ## The Pod IP address that the OBSERVED Pod reports.
      ##
      ## The address is the ONLY evidence that can tie an HTTP peer to a
      ## specific Pod: the peer address of the acquisition is compared
      ## with it. It is empty when the Pod address was not observed, and
      ## an empty address never establishes a peer (B-R04).
    ownerClusterUid*: string
      ## UID of the owning CNPG Cluster, derived from owner references.
    ownerKind*: string
      ## Kind of the owning reference, e.g. ``Cluster``.
    ownerName*: string
      ## Name of the owning reference.

  StorageIdentity* = object
    ## Identity of a PersistentVolumeClaim backing an instance.
    pvcRef*: ResourceRef
    instanceName*: InstanceName
    role*: string
      ## CNPG ``cnpg.io/pvcRole`` label, e.g. ``PG_DATA`` or ``PG_WAL``.
    volumeName*: string

  SourceKind* = enum
    skUnknown
    skKubernetes
    skFixture

  ObservationMeta* = object
    ## Provenance and timing of a single observation.
    source*: SourceKind
    contextName*: string
      ## Kubernetes context name. Empty for fixtures.
    observedAt*: string
      ## RFC3339 timestamp supplied by the caller. The domain never reads a clock.
    collectorVersion*: string

proc isComplete*(resource: ResourceRef): bool =
  ## A resource reference is complete when it carries both a UID and a
  ## resource version. Incomplete identity must never be treated as healthy.
  resource.uid.len > 0 and resource.resourceVersion.len > 0

proc `$`*(kind: ResourceKind): string =
  case kind
  of rkUnknown: "Unknown"
  of rkCnpgCluster: "Cluster"
  of rkPod: "Pod"
  of rkPvc: "PersistentVolumeClaim"
  of rkJob: "Job"
  of rkEvent: "Event"
  of rkLease: "Lease"
  of rkBackup: "Backup"

proc `$`*(kind: SourceKind): string =
  case kind
  of skUnknown: "unknown"
  of skKubernetes: "kubernetes"
  of skFixture: "fixture"
