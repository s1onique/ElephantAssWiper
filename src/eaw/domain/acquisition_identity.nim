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

import std/[tables, sets, algorithm]

import ./observation

type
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
    topologyChanged*: bool
      ## Whether the topology changed in ANY way during the acquisition.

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

proc establishAcquisitionIdentity*(before: ClusterObservation;
                                  after: ClusterObservation):
                                  AcquisitionIdentity =
  ## Establishes the identity of ONE acquisition round.
  ##
  ## The result reports the Pods that were REPLACED during the
  ## acquisition, and whether the PRIMARY moved during it. A replacement
  ## is a Pod UID that belongs to the same instance name in one observation
  ## and to a DIFFERENT Pod UID in the other.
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
  result.topologyChanged = result.replacedPods.len > 0 or
    result.primaryChanged or
    result.before.podUids != result.after.podUids or
    result.before.instanceNames != result.after.instanceNames

proc wasReplaced*(identity: AcquisitionIdentity; instanceName: string): bool =
  ## Whether one instance was REPLACED during the acquisition.
  for name in identity.replacedPods:
    if name == instanceName:
      return true
  false
