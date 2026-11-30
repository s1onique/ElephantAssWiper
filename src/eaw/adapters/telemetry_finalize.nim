## The shared finalization of a telemetry collection.
##
## The offline fixture path and the HTTP path must produce the SAME kind of
## collection, or the qualification of one path says nothing about the
## other. The predecessor finalized the fixture path with the sender
## reconciliation and the slot consumer resolution, and finalized the HTTP
## path with neither, so the operational path reported less than the
## fixture path (B-R08).
##
## The finalization is ONE function, and BOTH paths call it. It:
##
##  * reconciles the SENDER dimensions of the primary onto their standbys,
##    preserving the provenance of the REPORTING instance (W4);
##  * resolves the CONSUMER of every managed slot (M1-F06);
##  * applies the OBSERVED cluster configuration, so that the archive
##    backend is derived from the configuration and never from a default
##    (B-R11).
##
## The module is an adapter: it may read the configuration, but it never
## reads a clock and never touches the network.

import ./metrics_collector
import ./metrics_parser
import ./metrics_slots
import ../domain/telemetry
import ../domain/archive_backend
import ../domain/observation

type
  ClusterConfiguration* = object
    ## The configuration of a cluster, as it was OBSERVED.
    ##
    ## Every field is an INPUT. The adapter never fetches it, and it never
    ## assumes it (B-R11).
    archiveBackendName*: string
      ## The name of the archive backend that the configuration declares.
    managedSlotPrefix*: string
      ## The prefix of the operator managed replication slots.
      ##
      ## The operator exposes the prefix as
      ## ``.spec.replicationSlots.highAvailability.slotPrefix``. It is
      ## CONFIGURABLE, so a hardcoded prefix can only ever establish a
      ## CANDIDATE relationship (B-R14).
    observed*: bool
      ## Whether the configuration was actually observed.
    detail*: string
      ## A short, sanitized explanation of a configuration that could not
      ## be read.

proc senderProvenance*(collection: TelemetryCollection;
                        inst: InstanceTelemetry): TelemetryProvenance =
  ## The provenance of the sender dimensions that a primary reports.
  ##
  ## The provenance names the REPORTING instance, because the series came
  ## from that instance. The attribution to the standby is a separate
  ## fact, and it never rewrites the provenance of the source (W4).
  result.clusterUid = collection.clusterUid
  result.podUid = inst.podUid
  result.instanceName = inst.instanceName
  result.source = inst.provenanceSource
  result.observedAt = collection.observedAt
  result.collectionId = collection.collectionId

proc applySenderDimensions*(samples: seq[MetricSample];
                            collection: var TelemetryCollection;
                            reportingInstanceName: string;
                            reportingPodUid: string) =
  ## Attributes the sender dimensions of the PRIMARY to their standbys.
  ##
  ## The ``pg_stat_replication`` query is executed on the primary only,
  ## and the ``application_name`` label of a row names the STANDBY that
  ## the row describes. The sender dimensions therefore belong to that
  ## standby, and never to the primary that reported them (W4).
  ##
  ## The PROVENANCE names the REPORTING instance, independently of the
  ## standby that the row describes. The predecessor derived the
  ## provenance from the RECIPIENT of the attributed metrics, so the
  ## primary side evidence was attributed to the standby (B-R08).
  ##
  ## A standby whose sender dimensions were not reported keeps its
  ## MISSING state. An absent sender series is never an observed zero
  ## (W3).
  if samples.len == 0 or reportingInstanceName.len == 0:
    return
  var provenance: TelemetryProvenance
  provenance.clusterUid = collection.clusterUid
  provenance.podUid = reportingPodUid
  provenance.instanceName = reportingInstanceName
  provenance.source = "primary"
  provenance.observedAt = collection.observedAt
  provenance.collectionId = collection.collectionId
  for index in 0 ..< collection.instances.len:
    let standby = collection.instances[index].instanceName
    discard applySenderDimensions(samples, standby,
      collection.instances[index], provenance)

proc resolveSlotConsumers*(collection: var TelemetryCollection;
                           slotPrefix: string) =
  ## Resolves the CONSUMER of every managed slot of a collection.
  ##
  ## The slot OWNER is the instance that exposes the slot, and the slot
  ## CONSUMER is the standby that uses it. The two are DIFFERENT facts,
  ## and the predecessor attributed the slot to the instance that
  ## reported it (M1-F06).
  ##
  ## The consumer is resolved by the operator naming convention AND by
  ## the requirement that the consumer be a UNIQUE instance of the
  ## collection. A slot whose consumer cannot be uniquely established
  ## keeps an UNKNOWN consumer: the retention is then observed, but the
  ## consumer is not.
  ##
  ## The prefix is the OBSERVED prefix. A slot that does not carry it is
  ## not a managed slot, and its consumer stays UNKNOWN (B-R14).
  for index in 0 ..< collection.instances.len:
    var inst = collection.instances[index]
    for slotIndex in 0 ..< inst.slots.len:
      var slot = inst.slots[slotIndex]
      if slot.managed.state != esObserved or not slot.managed.value:
        # An UNMANAGED slot has no established consumer. The retention is
        # observed, the consumer is not (M1-F06, W4).
        slot.consumerPodUid = ObservedIdentity(state: esUnknown,
          detail: "the slot is not a managed slot of the operator")
        inst.slots[slotIndex] = slot
        continue
      let consumerName = slotConsumerName(slot.name, slotPrefix)
      if consumerName.len == 0:
        slot.consumerPodUid = ObservedIdentity(state: esUnknown,
          detail: "the slot name does not follow the managed slot convention")
        inst.slots[slotIndex] = slot
        continue
      var matches = 0
      var consumerUid = ""
      for candidate in collection.instances:
        if candidate.instanceName == consumerName:
          inc matches
          consumerUid = candidate.podUid
      if matches != 1 or consumerUid.len == 0:
        # An AMBIGUOUS or UNRESOLVED consumer is not an established
        # consumer.
        slot.consumerPodUid = ObservedIdentity(state: esUnknown,
          detail: "the consumer of the slot could not be uniquely established")
        inst.slots[slotIndex] = slot
        continue
      slot.consumerPodUid = ObservedIdentity(state: esObserved,
        podUid: consumerUid, instanceName: consumerName)
      inst.slots[slotIndex] = slot
    collection.instances[index] = inst

proc finalizeCollection*(collection: var TelemetryCollection;
                         primarySamples: seq[MetricSample];
                         configuration: ClusterConfiguration;
                         reportingInstanceName: string = "";
                         reportingPodUid: string = "") =
  ## Finalizes ONE telemetry collection.
  ##
  ## The function is the ONE finalization of the tree. The fixture path and
  ## the HTTP path both call it, so the two paths produce collections that
  ## differ only in their provenance (B-R08).
  ##
  ## The archive backend is derived from the OBSERVED configuration. A
  ## configuration that was not observed leaves the backend UNKNOWN, and
  ## an unknown backend carries no authority (B-R11).
  ##
  ## The REPORTING INSTANCE is the instance that reported the sender
  ## dimensions, independently of the standby that the reported rows
  ## describe. The predecessor derived the provenance from the RECIPIENT
  ## of the attributed metrics (B-R08).
  applySenderDimensions(primarySamples, collection, reportingInstanceName,
    reportingPodUid)
  # The prefix is the OBSERVED one. An EMPTY prefix means that the
  # operator manages no high availability slot, and it is never replaced
  # with the default (B-R15).
  let prefix = configuration.managedSlotPrefix
  resolveSlotConsumers(collection, prefix)
  if configuration.observed:
    let (backend, detail) = parseArchiveBackendName(configuration.archiveBackendName)
    collection.archiveBackend = backend
    collection.archiveBackendDetail = detail
  else:
    collection.archiveBackend = abUnknown
    collection.archiveBackendDetail = if configuration.detail.len > 0:
      configuration.detail else:
      "the cluster configuration was not observed"
