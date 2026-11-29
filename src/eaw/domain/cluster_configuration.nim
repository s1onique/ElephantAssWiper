## The observed configuration of a CNPG Cluster.
##
## The archive backend and the managed slot prefix are CONFIGURATION, and
## the configuration is OBSERVED. The predecessor derived the archive
## backend from the synthetic fixture manifest, and the operational HTTP
## path never read the cluster configuration at all, so the operational
## path always reported an UNKNOWN backend (B-R11).
##
## The module is PURE: it reads no file and consults no clock. The
## observed specification is an INPUT (W5, B-R11).
##
## The rules follow the operator contract:
##
##  * the in-core Barman Cloud backend is configured by
##    ``spec.backup.barmanObjectStore``;
##  * a plugin based backend is configured by ``spec.plugins`` with the
##    name of a backup plugin;
##  * the managed HA slot prefix is configured by
##    ``spec.replicationSlots.highAvailability.slotPrefix`` and defaults to
##    ``_cnpg_`` (B-R14).

import std/[json, strutils]

type
  ObservedClusterConfiguration* = object
    ## The configuration of a cluster, as it was OBSERVED.
    archiveBackendName*: string
      ## The name of the archive backend that the configuration declares.
    managedSlotPrefix*: string
      ## The prefix of the operator managed replication slots.
    observed*: bool
      ## Whether the configuration was actually observed.
    detail*: string
      ## A short, sanitized explanation.

const
  DefaultManagedSlotPrefix* = "_cnpg_"
    ## The DEFAULT prefix of the operator managed replication slots.
    ##
    ## The prefix is configurable. A prefix that was NOT observed is a
    ## CANDIDATE relationship, never positive consumer authority (B-R14).

proc pluginNames*(spec: JsonNode): seq[string] =
  ## The names of the plugins that the specification declares.
  if not spec.hasKey("plugins") or spec["plugins"].kind != JArray:
    return @[]
  for item in spec["plugins"].items:
    if item.kind != JObject:
      continue
    let name = if item.hasKey("name"): item["name"].getStr else: ""
    if name.len > 0:
      result.add name

proc isBackupPlugin*(name: string): bool =
  ## Whether a plugin name denotes a BACKUP plugin.
  ##
  ## The operator registers the Barman Cloud backup plugin under the name
  ## ``barman-cloud`` and the CNPG-I plugin under ``barman-cloud.cnpg.io``.
  ## The check is EXPLICIT, so that an unrecognised plugin never silently
  ## becomes the native backend (B-R11).
  let lowered = name.toLowerAscii
  lowered == "barman-cloud" or lowered == "barman-cloud.cnpg.io" or
    lowered == "barman" or lowered.startsWith("barman-cloud")

proc archiveBackendNameOf*(spec: JsonNode): string =
  ## The name of the archive backend that the specification declares.
  ##
  ## The result is EMPTY when the specification declares no backend. An
  ## empty result is NOT the native backend: it is an UNKNOWN backend
  ## (B-R11).
  var native = false
  if spec.hasKey("backup") and spec["backup"].kind == JObject:
    let backup = spec["backup"]
    if backup.hasKey("barmanObjectStore") and
       backup["barmanObjectStore"].kind == JObject:
      native = true
  var pluginBackups = 0
  for name in pluginNames(spec):
    if isBackupPlugin(name):
      inc pluginBackups
  if native and pluginBackups > 0:
    # More than one backend is configured. The configuration is
    # CONFLICTING, and a conflicting backend carries no authority.
    return "CONFLICTING_CONFIGURATION"
  if pluginBackups > 1:
    return "CONFLICTING_CONFIGURATION"
  if pluginBackups == 1:
    return "BARMAN_CLOUD_PLUGIN"
  if native:
    return "NATIVE_BARMAN"
  ""

proc managedSlotPrefixOf*(spec: JsonNode): string =
  ## The managed slot prefix that the specification declares.
  ##
  ## The result is the DEFAULT prefix when the specification does not
  ## declare one, because the operator itself applies the default. A
  ## prefix that was OBSERVED is authoritative for the managed slot
  ## relationship (B-R14).
  ##
  ## The prefix is EMPTY when the operator manages NO high availability
  ## slots. The operator creates no managed slot in that case, and a
  ## prefix that names a relationship that the operator does not create
  ## is a relationship that does not exist (B-R15).
  if spec.hasKey("replicationSlots") and
     spec["replicationSlots"].kind == JObject:
    let slots = spec["replicationSlots"]
    if slots.hasKey("highAvailability") and
       slots["highAvailability"].kind == JObject:
      let ha = slots["highAvailability"]
      # The ENABLEMENT is consulted first. A disabled high availability
      # means that the operator manages no slot at all (B-R15).
      if ha.hasKey("enabled") and ha["enabled"].kind == JBool and
         not ha["enabled"].getBool:
        return ""
      if ha.hasKey("slotPrefix") and ha["slotPrefix"].kind == JString:
        let prefix = ha["slotPrefix"].getStr
        if prefix.len > 0:
          return prefix
  DefaultManagedSlotPrefix

proc clusterConfigurationOf*(spec: JsonNode): ObservedClusterConfiguration =
  ## The observed configuration of a cluster specification.
  ##
  ## The specification is an INPUT. A specification that carries no
  ## ``spec`` object is an UNOBSERVED configuration, and an unobserved
  ## configuration carries no authority (B-R11).
  if spec.kind != JObject or not spec.hasKey("spec") or
     spec["spec"].kind != JObject:
    result.observed = false
    result.detail = "the cluster specification was not observed"
    return
  let clusterSpec = spec["spec"]
  result.observed = true
  result.archiveBackendName = archiveBackendNameOf(clusterSpec)
  result.managedSlotPrefix = managedSlotPrefixOf(clusterSpec)
  if result.archiveBackendName.len == 0:
    result.detail = "the cluster configuration declares no archive backend"
  elif result.archiveBackendName == "CONFLICTING_CONFIGURATION":
    result.detail = "the cluster configuration declares more than one archive backend"
  else:
    result.detail = "the archive backend was derived from the observed cluster configuration"
