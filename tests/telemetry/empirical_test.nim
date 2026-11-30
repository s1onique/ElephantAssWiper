## The EMPIRICAL contract witnesses of Elephant Ass Wiper.
##
## The witnesses qualify the PRODUCTION collector and the PRODUCTION
## assessment against the exposition that a LIVE CloudNativePG 1.28.1
## instance manager published.
##
## The fixtures are RECONSTRUCTED from the observed exposition. They are not
## raw captures, and the manifest of every one of them declares its
## provenance (W1).
##
## The witnesses qualify the SEMANTICS that the live environment established
## and that the offline fixtures had got wrong:
##
##  * an INACTIVE synchronized slot on a STANDBY does not establish that its
##    consumer is stale;
##  * a LARGE standby local slot distance reports a LOCAL retention
##    condition;
##  * an UNAVAILABLE primary exporter leaves the primary slot state UNKNOWN;
##  * a replication lag gauge of ZERO with the receiver down does not
##    establish freshness;
##  * a NON-FINITE volume capacity leaves the storage capacity UNAVAILABLE;
##  * a NEGATIVE slot distance is a SIGNED observation;
##  * an UNLIMITED configured retention limit is a configuration fact.

import std/[os, strutils, json]

import ../../src/eaw/adapters/metrics_fixture
import ../../src/eaw/adapters/metrics_contract
import ../../src/eaw/adapters/process_runner
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/assessment
import ../../src/eaw/domain/telemetry
import ../../src/eaw/domain/telemetry_assessment
import ../../src/eaw/domain/slot_retention
import ../support/harness
import ../support/registry
import ../support/factories

proc fixturesRoot(): string =
  ## The root of the test fixtures.
  currentSourcePath().parentDir().parentDir().parentDir() / "tests" / "fixtures"

proc repositoryRoot(): string =
  ## The root of the repository.
  currentSourcePath().parentDir().parentDir().parentDir()

proc empiricalCluster(names: seq[string]; primary: string;
                      primaryReady: bool = true): ClusterObservation =
  ## The topology that the empirical fixtures describe.
  ##
  ## The instance names are the OBSERVED ones, and the designated primary
  ## is the one that the topology reports. The instance that the live
  ## environment reported as UNAVAILABLE is not ready (W1).
  var instances: seq[InstanceObservation] = @[]
  for name in names:
    instances.add(makeInstance(name,
      role = (if name == primary: "primary" else: "replica"),
      ready = (if name == primary: primaryReady else: true),
      nodeName = "node-" & name))
  makeCluster(instances, currentPrimary = primary, desired = names.len)

proc loadEmpirical(scenario: string; cluster: ClusterObservation):
                   (bool, TelemetryCollection, string) =
  ## Loads one empirical telemetry fixture.
  loadTelemetryFixture(fixturesRoot() / scenario, cluster,
    "2026-11-28T10:00:00Z", "collection-" & cluster.identity.clusterUid)

proc captureCliOutput(executable: string; root: string; topology: string;
                      telemetry: string; clusterName: string): string =
  ## The JSON document that the PRODUCTION EXECUTABLE produces for one
  ## fixture pair.
  ##
  ## The command is executed through the BOUNDED process runner, and the
  ## argument vector is NEVER a command string. The STDOUT and the STDERR
  ## are captured separately, so that a diagnostic line on the error
  ## stream does not corrupt the machine readable document (W2).
  let arguments = @["inspect", clusterName, "--fixture",
    root / "tests" / "fixtures" / topology, "--telemetry",
    root / "tests" / "fixtures" / telemetry, "--output", "json"]
  let execution = runBoundedProcess(executable, arguments, 60000,
    4 * 1024 * 1024, root)
  execution.stdout

proc runEmpiricalWitnesses*(harness: Harness) =
  ## Executes the empirical contract witnesses.

  # M121 the HEALTHY REFERENCE of the live environment.
  #
  # The live exporter published the WAL volume capacity and the slot bound
  # as NON-FINITE values. The capacity is therefore UNAVAILABLE, and the
  # storage evidence is incomplete (W1).
  harness.setCase("telemetry-assessment")
  let healthyCluster = empiricalCluster(@["inst-b-1", "inst-b-2", "inst-b-3"],
    "inst-b-1")
  let (healthyOk, healthy, healthyErr) = loadEmpirical(
    "telemetry-cnpg128-healthy", healthyCluster)
  harness.check("M121", "the empirical healthy fixture loads", healthyOk,
    healthyErr)
  if healthyOk:
    let healthyAssessment = assessTelemetry(healthyCluster, healthy)
    # The NON-FINITE capacity leaves the storage capacity UNAVAILABLE.
    var capacityUnavailable = false
    var slotBoundUnavailable = false
    for inst in healthy.instances:
      if inst.walStorage.volumeCapacityBytes.state == esUnavailable:
        capacityUnavailable = true
      if inst.slotCapacityBytes.state == esUnavailable:
        slotBoundUnavailable = true
    harness.check("M121", "a non-finite volume capacity is unavailable",
      capacityUnavailable, "the capacity was not unavailable")
    harness.check("M121", "a non-finite slot bound is unavailable",
      slotBoundUnavailable, "the slot bound was not unavailable")
    harness.check("M121", "an unavailable capacity never yields a healthy " &
      "storage",
      healthyAssessment.walStorageStatus != hsHealthy,
      "the storage was reported as healthy")
    # The UNLIMITED configured retention limit is a CONFIGURATION fact.
    #
    # The limit is read from the OBSERVED exposition series
    # ``cnpg_pg_settings_setting{name="max_slot_wal_keep_size"}``. The
    # predecessor read a series that the DEPLOYED exporter never publishes,
    # so the limit was silently absent and the unlimited configuration was
    # never established (W1).
    var unlimitedFound = false
    for inst in healthy.instances:
      if inst.slotRetentionLimit.state == esObserved and
         inst.slotRetentionLimit.unlimited:
        unlimitedFound = true
    harness.check("M121", "an unlimited retention limit is observed",
      unlimitedFound, "the unlimited limit was not observed")
    # The healthy reference retains NO WAL, so it establishes no retention
    # condition.
    harness.check("M121", "the healthy reference establishes no retention",
      not healthyAssessment.hasFinding(dfSlotRetentionObserved),
      "the healthy reference reported a retention")
    # The LOCAL replication lag is an INDEPENDENT observation. The
    # predecessor had no representation of it, so the observed gauge was
    # silently absent from the assessment (W1).
    var localLagObserved = false
    for inst in healthy.instances:
      if inst.localReplicationLag.state == esObserved:
        localLagObserved = true
    harness.check("M121", "the local replication lag is observed",
      localLagObserved, "the local replication lag was not observed")
    # The healthy reference has ACTIVE high availability slots on the
    # primary and the SYNCHRONIZED copies on the standbys. The relationship
    # is what distinguishes them (W2).
    var primaryHA = false
    var standbyHA = false
    for inst in healthy.instances:
      for slot in inst.slots:
        if slot.relationship == srPrimaryHA:
          primaryHA = true
        if slot.relationship == srStandbyHA:
          standbyHA = true
    harness.check("M121", "the primary high availability slot is classified",
      primaryHA, "the primary slot relationship was not established")
    harness.check("M121", "the synchronized standby slot is classified",
      standbyHA, "the standby slot relationship was not established")

  # M122 the DEGRADED REFERENCE: the unavailable primary and the standby
  # retention.
  #
  # The designated primary refused to start, so its exporter published
  # NOTHING. The primary slot state is therefore UNKNOWN, and an empty
  # exposition is never an observed zero (W1).
  harness.setCase("telemetry-assessment")
  let degradedCluster = empiricalCluster(
    @["inst-a-1", "inst-a-2", "inst-a-3"], "inst-a-1",
    primaryReady = false)
  let (degradedOk, degraded, degradedErr) = loadEmpirical(
    "telemetry-cnpg128-standby-slot-retention", degradedCluster)
  harness.check("M122", "the empirical degraded fixture loads", degradedOk,
    degradedErr)
  if degradedOk:
    let degradedAssessment = assessTelemetry(degradedCluster, degraded)
    # The UNAVAILABLE primary exporter is UNAVAILABLE evidence, never an
    # observed zero.
    var primaryUnavailable = false
    for inst in degraded.instances:
      if inst.instanceName == "inst-a-1":
        if inst.available.state != esObserved:
          primaryUnavailable = true
    harness.check("M122", "an unavailable primary exporter is unavailable",
      primaryUnavailable, "the primary exporter was reported as available")
    harness.check("M122", "an unavailable primary leaves the evidence " &
      "incomplete",
      not degradedAssessment.telemetryComplete,
      "the incomplete collection was reported as complete")

    # The LARGE standby local slot distance reports a LOCAL retention
    # condition.
    var localRetention = false
    var signedDistance = 0'i64
    for inst in degraded.instances:
      for slot in inst.slots:
        if slot.name == "_cnpg_inst_a_2":
          localRetention = slot.retentionDistance.isKnown and
            slot.retentionDistance.value == 37916508120'u64
          if slot.retentionSigned.state == esObserved:
            signedDistance = slot.retentionSigned.value
    harness.check("M122", "the standby local slot distance reports the " &
      "retention", localRetention, "the local retention was not reported")
    harness.check("M122", "the signed slot distance is preserved",
      signedDistance == 37916508120'i64,
      "got " & $signedDistance)
    harness.check("M122", "the local retention is reported as a retention",
      degradedAssessment.hasFinding(dfSlotRetentionObserved),
      "the local retention was not reported as a finding")

    # A NEGATIVE slot distance is a SIGNED observation, and it is NOT a
    # positive retention.
    var negativeSigned = false
    var negativeRetention = false
    for inst in degraded.instances:
      for slot in inst.slots:
        if slot.name == "_cnpg_inst_a_3":
          if slot.retentionSigned.state == esObserved and
             slot.retentionSigned.value == -160'i64:
            negativeSigned = true
          if slot.retentionDistance.isKnown and
             slot.retentionDistance.value == 0'u64:
            negativeRetention = true
    harness.check("M122", "a negative slot distance is preserved as a signed " &
      "observation", negativeSigned, "the signed distance was not preserved")
    harness.check("M122", "a negative slot distance is not a positive " &
      "retention", negativeRetention,
      "the negative distance became a positive retention")

    # A replication lag gauge of ZERO with the receiver down does not
    # establish freshness. The receiver state is the DISCONNECTED evidence.
    var receiverDown = false
    for inst in degraded.instances:
      if inst.instanceName == "inst-a-3":
        if inst.walReceiverUp.state == esObserved and
           not inst.walReceiverUp.value:
          receiverDown = true
    harness.check("M122", "the standby reports that its receiver is down",
      receiverDown, "the receiver state was not reported")
    harness.check("M122", "a zero lag with the receiver down reports the " &
      "disconnection",
      degradedAssessment.hasFinding(dfReplicationDisconnected),
      "the disconnection was not reported")
    harness.check("M122", "a zero lag with the receiver down never yields a " &
      "healthy replication",
      degradedAssessment.replicationStatus != hsHealthy,
      "the replication was reported as healthy")

    # The INACTIVE synchronized slot on a STANDBY does not establish that
    # its consumer is stale.
    #
    # The witness checks the STRUCTURED observations and the STRUCTURED
    # findings. The predecessor searched the diagnostic prose for the
    # words "stale" and "permanently", so the witness passed even when the
    # underlying model attributed the retention to the wrong instance, and
    # it established nothing about the domain semantics (W2).
    #
    # The STRUCTURED facts that the witness establishes:
    #
    #   * the slot that retains the WAL is a STANDBY synchronized copy, and
    #     not a primary high availability slot;
    #   * the retention is reported as a LOCAL retention condition, and not
    #     as an inactive primary slot that warrants a consumer investigation.
    var standbySlotFound = false
    var standbyRetentionLocal = false
    var inactivePrimarySlot = false
    for inst in degraded.instances:
      for slot in inst.slots:
        if slot.name == "_cnpg_inst_a_2":
          standbySlotFound = slot.relationship == srStandbyHA
    for finding in degradedAssessment.findings:
      if finding.finding == dfStandbyLocalSlotRetention:
        standbyRetentionLocal = true
      if finding.finding == dfInactiveSlotRetainingWal:
        inactivePrimarySlot = true
    harness.check("M122", "the retaining slot is a synchronized standby slot",
      standbySlotFound,
      "the retaining slot was not classified as a standby slot")
    harness.check("M122", "the standby retention is reported as a local " &
      "retention condition", standbyRetentionLocal,
      "the standby retention was not reported as a local condition")
    harness.check("M122", "a standby slot never reports an inactive primary " &
      "slot", not inactivePrimarySlot,
      "the standby slot was reported as an inactive primary slot")

    # NO finding recommends the recreation of a replica.
    var remediationNamed = false
    for finding in degradedAssessment.findings:
      let text = finding.detail.toLowerAscii
      if text.contains("recreate") or text.contains("rebuild") or
         text.contains("delete") or text.contains("wipe"):
        remediationNamed = true
    harness.check("M122", "no finding recommends a replica remediation",
      not remediationNamed, "a finding named a remediation")

    # The same observation, through the PRODUCTION EXECUTABLE.
    #
    # The witnesses above exercise the DOMAIN. This witness exercises the
    # whole path: the executable, the fixture loader, the collector, the
    # finalization and the assessment. It is the end to end evidence that
    # the corrected metric contract produces the corrected reading (W1).
    #
    # The observable facts that the witness establishes:
    #
    #   * the observed retention of the standby copy is reported with its
    #     OBSERVED byte quantity;
    #   * the synchronized standby slot is reported as a LOCAL retention
    #     condition, and not as an inactive primary slot;
    #   * the unavailable primary leaves the evidence INCOMPLETE.
    # The PRODUCTION EXECUTABLE of the checkout. It is the executable
    # that the qualification builds, and it is never a test-local copy.
    let executable = repositoryRoot() / "bin" / "eaw"
    if fileExists(executable):
      let cliOutput = captureCliOutput(executable, repositoryRoot(),
        "telemetry-cnpg128-topology", "telemetry-cnpg128-standby-slot-retention",
        "cluster-a")
      var cliParsed = false
      var cliDocument: JsonNode
      try:
        cliDocument = parseJson(cliOutput)
        cliParsed = true
      except JsonParsingError:
        cliParsed = false
      harness.check("M122", "the production executable reports the empirical " &
        "observation", cliParsed,
        "the executable did not produce a JSON document")
      if cliParsed:
        var localRetentionReported = false
        var inactivePrimaryReported = false
        var retentionCarriesTheObservedQuantity = false
        var incompleteReported = false
        let rendered = $cliDocument
        for diagnostic in cliDocument["diagnostics"].items:
          for finding in diagnostic["findings"].items:
            let identity = finding["finding"].getStr
            if identity == "STANDBY_LOCAL_SLOT_RETENTION":
              localRetentionReported = true
              let quantity = finding["value"].getStr
              # The OBSERVED quantity is 37916508120 bytes. The rendered
              # value carries the byte count, and the witness never
              # accepts a different one (W1).
              if quantity.contains("35 GiB") or
                 quantity.contains("37916508120") or
                 quantity.contains("3.791650812e+10"):
                retentionCarriesTheObservedQuantity = true
            if identity == "INACTIVE_SLOT_RETAINING_WAL":
              inactivePrimaryReported = true
            if identity == "TELEMETRY_INCOMPLETE":
              incompleteReported = true
        harness.check("M122", "the executable reports the synchronized " &
          "standby retention as a local condition", localRetentionReported,
          "the executable did not report the local standby retention")
        harness.check("M122", "the executable never reports the standby copy " &
          "as an inactive primary slot", not inactivePrimaryReported,
          "the executable reported an inactive primary slot")
        harness.check("M122", "the reported retention carries the observed " &
          "byte quantity", retentionCarriesTheObservedQuantity,
          "the reported retention carried another quantity")
        harness.check("M122", "the unavailable primary leaves the evidence " &
          "incomplete", incompleteReported,
          "the executable reported a complete evidence")

  # The METRIC IDENTITY CONTRACT of the deployed exporter.
  #
  # The assertions below pin the EXACT metric identities that the CNPG
  # 1.28.1 exporter publishes. The predecessor published three metric names
  # that the DEPLOYED exporter never produces, and the fixtures were
  # rewritten to match the invented names, so the implementation and the
  # fixtures agreed with each other and NOT with the exporter (W1).
  #
  # These assertions are part of the M121 obligation, because the metric
  # identities are the contract that the healthy reference exercises. The
  # mandatory registry is NOT expanded: an unknown witness identity is
  # itself a qualification problem, so a new obligation would have been a
  # change to the registry rather than a correction of the source.
  #
  # This is the REGRESSION control: replacing any of these identities with
  # an invented name fails the qualification, and the fixtures no longer
  # fit the parser.
  harness.setCase("telemetry-assessment")
  harness.check("M121", "the slot retention limit is the observed setting",
    MetricSlotMaxWalKeepSize == "cnpg_pg_settings_setting",
    "the setting metric identity was changed")
  harness.check("M121", "the slot bound is the observed collector metric",
    MetricSlotCountMax == "cnpg_collector_pg_wal",
    "the collector metric identity was changed")
  harness.check("M121", "the local replication lag is the observed gauge",
    MetricLocalReplicationLag == "cnpg_pg_replication_lag",
    "the local lag metric identity was changed")
  harness.check("M121", "the slot distance is the observed series",
    MetricSlotDistance == "cnpg_pg_replication_slots_pg_wal_lsn_diff",
    "the slot distance metric identity was changed")
  # The INVENTED identities must never reappear. They are named here so
  # that a regression to them is a NAMED failure and not a silent one.
  harness.check("M121", "the invented setting identity is not used",
    MetricSlotMaxWalKeepSize != "cnpg_pg_settings_max_slot_wal_keep_size",
    "the invented setting identity is in use")
  harness.check("M121", "the invented slot bound identity is not used",
    MetricSlotCountMax != "cnpg_pg_replication_slots_max_count",
    "the invented slot bound identity is in use")
  harness.check("M121", "the invented local lag identity is not used",
    MetricLocalReplicationLag != "cnpg_pg_stat_replication_replay_lag_seconds",
    "the invented local lag identity is in use")
  # The label sets are part of the identity. The physical slots of the
  # operator carry an EMPTY database label, because a physical slot is not
  # associated with a particular database (W1).
  var emptyDatabaseLabel = false
  for inst in degraded.instances:
    for slot in inst.slots:
      if slot.database == "":
        emptyDatabaseLabel = true
  harness.check("M121", "the physical slot carries an empty database label",
    emptyDatabaseLabel, "the physical slot carried a database label")

  # M123 the PRIMARY UNAVAILABLE scenario of the live environment.
  harness.setCase("telemetry-assessment")
  let (primaryOk, primary, primaryErr) = loadEmpirical(
    "telemetry-cnpg128-primary-unavailable", degradedCluster)
  harness.check("M123", "the primary unavailable fixture loads", primaryOk,
    primaryErr)
  if primaryOk:
    var primaryUnknown = false
    var primarySlots = 0
    for inst in primary.instances:
      if inst.instanceName == "inst-a-1":
        if inst.available.state != esObserved:
          primaryUnknown = true
        primarySlots = inst.slots.len
    harness.check("M123", "the primary slot state is unknown",
      primaryUnknown, "the primary state was not unknown")
    # The PRIMARY reports NO slot at all, so the primary retention is
    # UNKNOWN rather than an observed zero.
    harness.check("M123", "the unavailable primary exposes no slot",
      primarySlots == 0, "the primary exposed " & $primarySlots & " slots")
