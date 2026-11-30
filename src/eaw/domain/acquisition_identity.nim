## The identity of an acquisition round.
##
## An acquisition reads the topology, collects the exposition of every
## exporter, and then reads the topology AGAIN. The two observations bound
## the acquisition, and their DIFFERENCE is the evidence that the topology
## changed WHILE the exposition was collected.
##
## The predecessor never established the second observation, so a Pod that
## was REPLACED during the acquisition, or a cluster whose PRIMARY moved
## during the acquisition, produced a collection that looked authoritative
## (B-R06, W2).
##
## The module is PURE: it reads no clock and consults no adapter. The two
## observations are INPUTS.

import std/[tables, algorithm]

import ./observation

type
  AcquisitionValidity* = enum
    ## The validity of the ACQUISITION IDENTITY of one round.
    ##
    ## The predecessor represented the validity with a single
    ## ``topologyChanged`` boolean whose default was FALSE, and a
    ## default of FALSE cannot distinguish "the topology did not change"
    ## from "the second observation never happened" (B-R05).
    ##
    ## The states are therefore EXPLICIT:
    ##
    ##  * ``avEstablished``    both observations were made and they agree.
    ##  * ``avConflicting``    both observations were made and they
    ##                          DISAGREE: a Pod was replaced, the primary
    ##                          moved, or the cluster identity changed.
    ##  * ``avUnavailable``    the second observation FAILED, or the
    ##                          cluster disappeared.
    ##  * ``avUnobserved``     the second observation was NEVER PERFORMED.
    ##
    ## The ORDER of the states is part of the CONTRACT. The FIRST state is
    ## the DEFAULT of a default constructed identity, and the default MUST
    ## NOT be an established one. An ordinary Nim enum defaults to its
    ## first value, so ``avEstablished`` as the first value made every
    ## default constructed identity an ESTABLISHED acquisition, and the
    ## default was therefore indistinguishable from positive evidence
    ## (D-R01).
    avUnobserved
      ## The second observation was never performed, or the identity was
      ## never established.
      ##
      ## This is the DEFAULT state of a default constructed identity. A
      ## default constructed identity carries NO acquisition authority, and
      ## it must never be reported as an established acquisition (D-R01).
    avUnavailable
      ## The second observation could not be made.
      ##
      ## The acquisition cannot be bounded by a before and an after
      ## observation, so the identity of the round is NOT established.
    avConflicting
      ## The observations disagree.
      ##
      ## A replaced Pod, a changed primary and a changed cluster identity
      ## are all CONFLICTING evidence: the collection describes an
      ## intermediate state that was never observed as a whole.
    avEstablished
      ## Both observations were made and the identities are consistent.
      ##
      ## The evidence is established WITHIN THE OBSERVATIONAL LIMITS: the
      ## acquisition describes a topology that was observed at its start
      ## and at its end, and it never proves that the topology did not
      ## change in between.

  TopologySnapshot* = object
    ## The identity of the observed topology at ONE moment.
    clusterUid*: string
      ## The UID of the observed cluster.
    podUids*: seq[string]
      ## The Pod UIDs of the observed instances, SORTED.
    instanceNames*: seq[string]
      ## The CNPG instance names of the observed instances, SORTED.
    primary*: string
      ## The name of the current primary, when it was observed.

  AcquisitionIdentity* = object
    ## The identity of one acquisition round.
    before*: TopologySnapshot
      ## The topology BEFORE the acquisition.
    after*: TopologySnapshot
      ## The topology AFTER the acquisition.
    replacedPods*: seq[string]
      ## The instance names whose Pod was REPLACED during the acquisition.
    primaryChanged*: bool
      ## Whether the current primary CHANGED during the acquisition.
    clusterChanged*: bool
      ## Whether the identity of the CLUSTER changed during the
      ## acquisition.
      ##
      ## A cluster whose UID changed is a DIFFERENT cluster, and the
      ## collection then describes a cluster that was never observed as a
      ## whole (B-R05).
    topologyChanged*: bool
      ## Whether the topology changed in ANY way during the acquisition.
    validity*: AcquisitionValidity
      ## The validity of the acquisition identity.
      ##
      ## The validity is the AUTHORITY of the round. Only an
      ## ``avEstablished`` validity establishes the acquisition, and the
      ## other three states are explicit (B-R05).

proc snapshotOf*(cluster: ClusterObservation): TopologySnapshot =
  ## The identity of the observed topology at ONE moment.
  ##
  ## The snapshot carries the Pod UIDs and the instance names, and both are
  ## SORTED so that the comparison is independent of the order in which the
  ## instances were observed.
  result.clusterUid = cluster.identity.clusterUid
  var uids: seq[string] = @[]
  var names: seq[string] = @[]
  for inst in cluster.instances:
    uids.add inst.identity.podRef.uid
    names.add inst.identity.instanceName
  uids.sort()
  names.sort()
  result.podUids = uids
  result.instanceNames = names
  if cluster.currentPrimary.isKnown:
    result.primary = cluster.currentPrimary.value

proc identitiesPresent(before: TopologySnapshot; after: TopologySnapshot): bool =
  ## Whether BOTH observations carry a POSITIVE identity.
  ##
  ## The cluster identity and every Pod identity must be present on both
  ## sides. A missing identity is not equal to a missing identity, so the
  ## comparison of two absent identities established a round that was
  ## never identified (D-R01).
  if before.clusterUid.len == 0 or after.clusterUid.len == 0:
    return false
  if before.podUids.len != after.podUids.len:
    return false
  for index in 0 ..< before.podUids.len:
    if before.podUids[index].len == 0 or after.podUids[index].len == 0:
      return false
  true

proc establishAcquisitionIdentity*(before: ClusterObservation;
                                  after: ClusterObservation):
                                  AcquisitionIdentity =
  ## Establishes the identity of ONE acquisition round.
  ##
  ## The result reports the Pods that were REPLACED during the
  ## acquisition, and whether the PRIMARY moved during it. A replacement
  ## is a Pod UID that belongs to the same instance name in one
  ## observation and to a DIFFERENT Pod UID in the other.
  ##
  ## The CLUSTER identity is compared as well. The predecessor recorded
  ## the cluster UIDs but never compared them, so a cluster that was
  ## REPLACED during the acquisition produced an identity that reported
  ## no change (B-R05).
  result.before = snapshotOf(before)
  result.after = snapshotOf(after)
  var beforeUids = initTable[string, string]()
  for inst in before.instances:
    beforeUids[inst.identity.instanceName] = inst.identity.podRef.uid
  var afterUids = initTable[string, string]()
  for inst in after.instances:
    afterUids[inst.identity.instanceName] = inst.identity.podRef.uid
  for name in beforeUids.keys:
    if name notin afterUids:
      # The instance DISAPPEARED during the acquisition.
      result.replacedPods.add name
      continue
    if beforeUids[name] != afterUids[name]:
      # The instance was REPLACED during the acquisition: the same
      # instance name carries a DIFFERENT Pod UID.
      result.replacedPods.add name
  result.primaryChanged = result.before.primary != result.after.primary
  # The CLUSTER identity. A cluster whose UID changed is a DIFFERENT
  # cluster (B-R05).
  result.clusterChanged = result.before.clusterUid != result.after.clusterUid
  result.topologyChanged = result.replacedPods.len > 0 or
    result.primaryChanged or result.clusterChanged or
    result.before.podUids != result.after.podUids or
    result.before.instanceNames != result.after.instanceNames
  # The validity. Both observations were made, so the round is either
  # ESTABLISHED or CONFLICTING (B-R05).
  result.validity = if result.topologyChanged: avConflicting else: avEstablished
  # The POSITIVE EVIDENCE of the identity. An UNEQUAL pair of identities is
  # a conflict, but a MISSING identity is not a conflict: it is an
  # observation that never established anything.
  #
  # The cluster identity and every Pod identity must be PRESENT on BOTH
  # sides. A missing identity is never equal to a missing identity, so the
  # comparison alone accepted two absent identities as an ESTABLISHED
  # acquisition (D-R01).
  if not identitiesPresent(result.before, result.after):
    # The round cannot be bounded by two IDENTIFIED observations, so it
    # carries no acquisition authority.
    result.validity = avUnavailable

proc unobservedAcquisitionIdentity*(): AcquisitionIdentity =
  ## The identity of an acquisition that was NEVER BOUNDED by a second
  ## observation.
  ##
  ## The validity is ``avUnobserved``. The default identity is never
  ## reported as an established one: an acquisition that was not bounded
  ## by a before and an after observation has NO acquisition identity
  ## (B-R05).
  result.validity = avUnobserved

proc unavailableAcquisitionIdentity*(before: ClusterObservation):
                                    AcquisitionIdentity =
  ## The identity of an acquisition whose SECOND observation FAILED.
  ##
  ## The validity is ``avUnavailable``. The before observation is
  ## retained, so that the caller can report what was observed, and the
  ## round is never reported as established (B-R05).
  result.before = snapshotOf(before)
  result.validity = avUnavailable

proc establishesAcquisition*(identity: AcquisitionIdentity): bool =
  ## Whether the acquisition identity ESTABLISHES the round.
  ##
  ## Only an ``avEstablished`` validity does. A conflicting round
  ## describes an intermediate state, an unavailable round was not
  ## bounded, and an unobserved round was never bounded at all (B-R05).
  identity.validity == avEstablished

proc `$`*(validity: AcquisitionValidity): string =
  ## The stable name of a validity state.
  case validity
  of avEstablished: "ESTABLISHED"
  of avConflicting: "CONFLICTING"
  of avUnavailable: "UNAVAILABLE"
  of avUnobserved: "UNOBSERVED"

proc wasReplaced*(identity: AcquisitionIdentity; instanceName: string): bool =
  ## Whether one instance was REPLACED during the acquisition.
  for name in identity.replacedPods:
    if name == instanceName:
      return true
  false
