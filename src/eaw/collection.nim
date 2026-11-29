## The live Kubernetes collection for Elephant Ass Wiper.
##
## The module holds the shell that turns a bounded kubectl collection into
## an observation. It is separated from the CLI so that the command line
## interface stays readable, and so that no file exceeds the source length
## limit (ENG-03).
##
## Permission denied, a transport failure, a malformed response and an
## unsupported API are never interpreted as an empty collection.
##
## The namespace scope is applied consistently to every supporting
## collection: ``-A`` spans every namespace, an explicit namespace restricts
## it and the default resolves to the context namespace. The scope is never
## silently expanded (F03, C07, C08).

import std/[times]

import ./domain/identity
import ./domain/observation
import ./domain/normalization
import ./engine/inspect
import ./adapters/kubernetes

type
  ExitCode* = enum
    ## The documented exit codes of the command line interface.
    ecSuccess = 0
    ecInternalError = 1
    ecInvalidArguments = 2
    ecNotFound = 3
    ecObservationIncomplete = 4
    ecUnsupported = 5

proc nowTimestamp*(): string =
  ## The current UTC time in RFC3339 form.
  ##
  ## The domain never reads a clock. The timestamp is captured here, at the
  ## boundary of the observation, so that a live observation always carries
  ## its acquisition time (C22).
  ##
  ## The timestamp carries the FRACTIONAL SECOND part, because the
  ## Kubernetes timestamps do, and the Lease evaluation must interpret the
  ## two in the same way (B-R09).
  utc(now()).format("yyyy-MM-dd'T'HH:mm:ss'.'fff'Z'")

proc nowTimestampUnix*(): int64 =
  ## The current UTC time as UNIX seconds.
  ##
  ## The value is the SAME moment that ``nowTimestamp`` reports. The Lease
  ## freshness is evaluated against the observation time, so the live path
  ## must pass it into the normalization (B-R09).
  utc(now()).toTime.toUnix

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
  # The observation time is passed into the normalization, so that the
  # Lease freshness is EVALUATED against the moment of the observation.
  # The predecessor omitted it, so a live observation never established
  # the freshness of its Lease (B-R09).
  let normalized = normalizeObservation(resources, target, nowTimestampUnix())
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
