## The slot level facts of the CloudNativePG instance manager exposition.
##
## The module holds the collection of the facts that the upstream exporter
## publishes about the REPLICATION SLOTS of an instance:
##
##  * the SIGNED distance of every slot;
##  * the CONFIGURED retention limit of the slots;
##  * the EXPORTER DERIVED bound of the number of slots.
##
## The module is a separate one because the collector grew past the source
## length limit (ENG-03).

import std/[options, math, strutils]

import ./metrics_parser
import ./metrics_contract
import ../domain/observation
import ../domain/telemetry
import ../domain/slot_retention

proc managedSlotFlag*(slotName: string; slotPrefix: string;
                     provenance: TelemetryProvenance): ObservedFlag =
  ## Whether a slot is a MANAGED slot of the operator.
  ##
  ## The operator manages its HA replication slots under a CONFIGURABLE
  ## prefix, ``_cnpg_`` by default. The prefix is an OBSERVED input: a
  ## physical slot outside the observed prefix is NOT a managed HA slot,
  ## it belongs to another mechanism, and EAW must not attribute its
  ## retention to the operator (M1-F06, B-R14).
  ##
  ## The management status is a SEPARATE fact from the slot type. A
  ## physical slot can be managed, and a logical slot never is.
  if slotPrefix.len > 0 and slotName.startsWith(slotPrefix):
    knownFlag(true, provenance)
  else:
    knownFlag(false, provenance)

proc slotConsumerName*(slotName: string; slotPrefix: string): string =
  ## The instance name that the operator convention attributes a managed
  ## slot to.
  ##
  ## The operator names its managed HA slot after the STANDBY that
  ## consumes it: the slot ``elephant_3`` is the slot that the standby
  ## ``elephant-3`` consumes, and it lives on the PRIMARY.
  ##
  ## The result is EMPTY when the name does not follow the convention. An
  ## empty result means that the consumer is NOT established, and it never
  ## means that the consumer is the reporting instance (M1-F06).
  if slotPrefix.len == 0 or not slotName.startsWith(slotPrefix):
    return ""
  let suffix = slotName[slotPrefix.len .. ^1]
  if suffix.len == 0:
    return ""
  # The convention replaces the underscore of the instance name with a
  # hyphen: the slot ``elephant_3`` belongs to the instance ``elephant-3``.
  suffix.replace("_", "-")

proc signedDistance*(sample: Option[MetricSample]): ObservedSignedBytes =
  ## The SIGNED slot distance that one sample carries.
  ##
  ## The distance is the result of ``pg_wal_lsn_diff`` and it is SIGNED. A
  ## negative distance is a valid observation: it means that the slot is
  ## ahead of the reported LSN. The predecessor sent the signed metric
  ## through the GENERIC UNSIGNED BYTE PARSER, so the original measurement
  ## was lost (W1).
  if sample.isNone:
    return missingSignedBytes("the slot retention distance was not reported")
  let found = sample.get()
  if found.kind == mvNonFinite:
    return unavailableSignedBytes(
      "the slot retention distance is not a finite number")
  if found.kind == mvInvalid:
    return invalidSignedBytes("the slot retention distance is not a number")
  if found.value != floor(found.value):
    return invalidSignedBytes(
      "the slot retention distance is not a whole number")
  # BOTH bounds are checked BEFORE the conversion. The predecessor checked
  # only the upper bound, so a distance below the lower bound of the
  # signed 64-bit integer was converted into a truncated value (W1).
  if found.value > 9.223372036854775e18:
    return invalidSignedBytes(
      "the slot retention distance does not fit into a signed 64-bit integer")
  if found.value < -9.223372036854775e18:
    return invalidSignedBytes(
      "the slot retention distance is below the signed 64-bit integer range")
  observedSignedBytes(int64(found.value))

proc retentionEstimate*(distance: ObservedSignedBytes;
                        provenance: TelemetryProvenance): ObservedBytes =
  ## The NONNEGATIVE retention estimate that a signed distance implies.
  ##
  ## A positive distance is a retention of that many bytes. A NEGATIVE
  ## distance means that the slot is ahead of the reported LSN, so the
  ## retention is ZERO. The estimate is DERIVED from the signed
  ## measurement, and the signed measurement remains the observation (W1).
  ##
  ## The evidence state of the estimate FOLLOWS the evidence state of the
  ## signed measurement. The predecessor mapped EVERY non-observed signed
  ## measurement to ``missing``, so an ``invalid`` or an ``unavailable``
  ## measurement was reported as an authoritatively absent one, and the
  ## distinction between them was lost (W1).
  case distance.state
  of esObserved:
    discard
  of esUnobserved:
    return missingBytes("the slot distance was never collected", provenance)
  of esMissing:
    return missingBytes("the slot distance was not reported", provenance)
  of esUnavailable:
    return unavailableBytes("the slot distance could not be collected",
      provenance)
  of esInvalid:
    return invalidBytes("the slot distance was not a valid measurement",
      provenance)
  of esUnknown:
    return missingBytes("the slot distance was not established", provenance)
  of esUnsupported:
    return ObservedBytes(state: esUnsupported,
      detail: "the slot distance is not supported by the exporter",
      provenance: provenance)
  of esConflicting:
    return ObservedBytes(state: esConflicting,
      detail: "two sources disagree about the slot distance",
      provenance: provenance)
  if distance.value <= 0:
    return knownBytes(0'u64, provenance)
  knownBytes(uint64(distance.value), provenance)

proc retentionLimit*(samples: seq[MetricSample]): SlotRetentionLimit =
  ## The CONFIGURED retention limit of the replication slots.
  ##
  ## The upstream ``pg_settings`` query publishes the setting NAME as a
  ## LABEL and the setting VALUE as the measurement. The series is
  ## therefore ``cnpg_pg_settings_setting{name="max_slot_wal_keep_size"}``
  ## (W1).
  ##
  ## The setting is published in MEGABYTES, and the value ``-1`` means that
  ## the retention is UNLIMITED. The limit is a CONFIGURATION fact: it
  ## establishes no retention and no pressure (W1).
  let keepSize = sampleValue(samples, MetricSlotMaxWalKeepSize,
    @["name"])
  if keepSize.isNone:
    return missingSlotRetentionLimit(
      "the exporter did not report the slot retention limit")
  let found = keepSize.get()
  if found.kind != mvFinite:
    return unavailableSlotRetentionLimit(
      "the slot retention limit is not a finite number")
  if found.value == -1.0:
    return unlimitedSlotRetentionLimit()
  if found.value < 0.0:
    return unavailableSlotRetentionLimit("the slot retention limit is negative")
  if found.value != floor(found.value):
    return unavailableSlotRetentionLimit(
      "the slot retention limit is not a whole number of megabytes")
  # The conversion to bytes is BOUNDED before it is performed, so that a
  # value that does not fit into an unsigned 64-bit integer is never
  # truncated into a plausible limit (W1).
  if found.value > 1.8446744073709552e19 / (1024.0 * 1024.0):
    return unavailableSlotRetentionLimit(
      "the slot retention limit does not fit into an unsigned 64-bit integer")
  knownSlotRetentionLimit(uint64(found.value * 1024.0 * 1024.0))

proc capacityBytes*(sample: Option[MetricSample];
                     provenance: TelemetryProvenance;
                     missingDetail: string): ObservedBytes =
  ## The CAPACITY that one sample carries.
  ##
  ## A NON-FINITE capacity is UNAVAILABLE, not invalid. The live exporter
  ## published the WAL volume capacity as ``NaN``, and the meaning of that
  ## value is that the exporter could NOT DERIVE the capacity. The capacity
  ## is therefore unavailable, and it is never an observed zero and never a
  ## bound that the storage assessment may rely on (W1).
  if sample.isNone:
    return missingBytes(missingDetail, provenance)
  let found = sample.get()
  if found.kind == mvNonFinite:
    return unavailableBytes("the capacity is not a finite number", provenance)
  if found.kind == mvInvalid:
    return invalidBytes("the capacity is not a number", provenance)
  if found.value < 0.0:
    return invalidBytes("the capacity is negative", provenance)
  if found.value != floor(found.value):
    return invalidBytes("the capacity is not a whole number", provenance)
  # The upper bound is checked BEFORE the conversion, so that a value that
  # does not fit into an unsigned 64-bit integer is never truncated into a
  # plausible capacity (W1).
  if found.value > 1.8446744073709552e19:
    return invalidBytes(
      "the capacity does not fit into an unsigned 64-bit integer", provenance)
  knownBytes(uint64(found.value), provenance)

proc slotCapacity*(samples: seq[MetricSample];
                   provenance: TelemetryProvenance): ObservedBytes =
  ## The EXPORTER DERIVED bound of the retention of the replication slots.
  ##
  ## The upstream collector publishes the bound through the ``value`` label
  ## of ``cnpg_collector_pg_wal``, as ``value="slots_max"`` (W1).
  ##
  ## The bound is expressed in WAL SEGMENTS, and the exporter publishes it
  ## as a NON-FINITE value when the setting ``max_slot_wal_keep_size`` is
  ## ``-1``, that is, when the retention is UNLIMITED. The bound is
  ## therefore UNAVAILABLE, and an unavailable bound is never a bound of
  ## zero (W1).
  let slotMax = sampleValueByLabel(samples, MetricSlotCountMax, "value",
    "slots_max")
  if slotMax.isNone:
    return missingBytes("the exporter did not report the slot capacity",
      provenance)
  let found = slotMax.get()
  if found.kind == mvNonFinite:
    return unavailableBytes("the slot capacity is not a finite number",
      provenance)
  if found.kind == mvInvalid:
    return invalidBytes("the slot capacity is not a number", provenance)
  if found.value < 0.0:
    return invalidBytes("the slot capacity is negative", provenance)
  if found.value != floor(found.value):
    return invalidBytes("the slot capacity is not a whole number", provenance)
  # The bound is a COUNT of WAL SEGMENTS. It is bounded before the
  # conversion, so that a value that does not fit into an unsigned 64-bit
  # integer is never truncated (W1).
  if found.value > 1.8446744073709552e19:
    return invalidBytes(
      "the slot capacity does not fit into an unsigned 64-bit integer",
      provenance)
  knownBytes(uint64(found.value), provenance)
