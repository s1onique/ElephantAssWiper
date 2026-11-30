## The slot retention facts of Elephant Ass Wiper that carry a SIGNED
## measurement.
##
## The upstream exporter publishes the slot distance as the result of
## ``pg_wal_lsn_diff``, and that result is SIGNED: a negative distance means
## that the slot is AHEAD of the reported LSN, and it is not a byte count
## that a negative number of bytes could describe.
##
## The predecessor sent the signed metric through the GENERIC UNSIGNED BYTE
## PARSER, so a negative distance became an INVALID byte quantity and the
## original measurement was LOST. The measurement is therefore retained in
## its SIGNED form, and the nonnegative retention estimate is derived
## SEPARATELY, where the semantics justify it (W1).
##
## The module is PURE: it reads no clock, consults no adapter and performs
## no I/O. The observations are INPUTS.

import ./observation

type
  SlotRelationship* = enum
    ## The RELATIONSHIP between a replication slot and the instance that
    ## exposes it.
    ##
    ## The relationship is a STRUCTURED fact. It is not the same fact as
    ## the retention, and it is not the same fact as the activity: an
    ## inactive slot on a standby is a different situation from an inactive
    ## slot on the primary (W2).
    srUnknown
      ## The relationship was not established.
      ##
      ## This is the FIRST member on purpose: an unconstructed value must
      ## never be mistaken for an established relationship. Unknown is not
      ## healthy.
    srPrimaryHA
      ## A HIGH AVAILABILITY slot of the PRIMARY.
      ##
      ## The primary holds the slot that an active streaming standby
      ## consumes. An inactive primary HA slot is a potential consumer
      ## problem, and it REQUIRES CORROBORATION: the slot alone does not
      ## establish that the consumer is disconnected.
    srStandbyHA
      ## The SYNCHRONIZED copy of a high availability slot on a STANDBY.
      ##
      ## The operator maintains the synchronized state of the primary HA
      ## slots on the standbys, so that a standby can be promoted without
      ## recreating the slots. A standby HA slot is normally inactive,
      ## because no local WAL sender consumes it.
      ##
      ## An inactive standby HA slot does NOT imply that the designated
      ## consumer is disconnected. It reports a LOCAL retention condition
      ## at most, and it is never proof of a consumer failure (W2).
    srExternalPhysical
      ## A physical slot that belongs to ANOTHER mechanism.
      ##
      ## A physical slot outside the operator managed prefix is not a high
      ## availability slot, and its retention is not the operator's
      ## responsibility.
    srLogical
      ## A LOGICAL slot.
      ##
      ## A logical slot belongs to a publication and its consumer is a
      ## subscriber, not a streaming standby.

  ObservedSignedBytes* = object
    ## A SIGNED byte quantity with its evidence state.
    state*: EvidenceState
    value*: int64
      ## The observed quantity. Meaningful only when the state is
      ## ``esObserved``.
    detail*: string
      ## A short, sanitized explanation of a non-observed quantity.

  SlotRetentionLimit* = object
    ## The CONFIGURED retention limit of the replication slots.
    ##
    ## PostgreSQL caps the WAL that a replication slot may retain with the
    ## ``max_slot_wal_keep_size`` setting. The setting is expressed in
    ## MEGABYTES, and the value ``-1`` means that the retention is
    ## UNLIMITED.
    ##
    ## An unlimited limit is a CONFIGURATION fact. It is not an observation
    ## of WAL, and it never establishes that any WAL is retained (W1).
    state*: EvidenceState
    unlimited*: bool
      ## Whether the configured limit is UNLIMITED.
    limitBytes*: uint64
      ## The configured limit, in bytes. It is meaningful only when the
      ## limit is finite.
    detail*: string
      ## A short, sanitized explanation of a non-observed limit.

proc observedSignedBytes*(value: int64): ObservedSignedBytes =
  ## An observed SIGNED byte quantity.
  ObservedSignedBytes(state: esObserved, value: value)

proc missingSignedBytes*(detail: string): ObservedSignedBytes =
  ## An authoritatively absent SIGNED byte quantity.
  ObservedSignedBytes(state: esMissing, detail: detail)

proc unavailableSignedBytes*(detail: string): ObservedSignedBytes =
  ## A SIGNED byte quantity that could not be collected.
  ObservedSignedBytes(state: esUnavailable, detail: detail)

proc invalidSignedBytes*(detail: string): ObservedSignedBytes =
  ## A SIGNED byte quantity whose payload was not a number.
  ObservedSignedBytes(state: esInvalid, detail: detail)

proc knownSlotRetentionLimit*(limitBytes: uint64): SlotRetentionLimit =
  ## A FINITE configured retention limit.
  SlotRetentionLimit(state: esObserved, unlimited: false,
    limitBytes: limitBytes)

proc unlimitedSlotRetentionLimit*(): SlotRetentionLimit =
  ## An UNLIMITED configured retention limit.
  ##
  ## The value ``-1`` of the setting means that the slots may retain WAL
  ## without an upper bound. It is a configuration fact, and it establishes
  ## neither a retention nor a pressure (W1).
  SlotRetentionLimit(state: esObserved, unlimited: true)

proc missingSlotRetentionLimit*(detail: string): SlotRetentionLimit =
  ## An authoritatively absent configured retention limit.
  SlotRetentionLimit(state: esMissing, detail: detail)

proc unavailableSlotRetentionLimit*(detail: string): SlotRetentionLimit =
  ## A configured retention limit that could not be collected.
  SlotRetentionLimit(state: esUnavailable, detail: detail)

proc slotRelationship*(slotType: string; managed: bool; onPrimary: bool):
                        SlotRelationship =
  ## The RELATIONSHIP that a slot has with the instance that exposes it.
  ##
  ## The classification is a PURE function of the OBSERVED facts: the
  ## slot type, the managed status and the role of the exposing instance.
  ## It reads no clock, consults no adapter and performs no I/O (W2).
  ##
  ## A LOGICAL slot is a logical slot, whatever the prefix says. The
  ## operator does not manage logical slots, and a logical slot has a
  ## subscriber rather than a streaming standby as its consumer.
  if slotType == "logical":
    return srLogical
  # A physical slot outside the operator managed prefix belongs to ANOTHER
  # mechanism. Its retention is not the operator's high availability
  # retention, and it is never attributed to the operator.
  if not managed:
    return srExternalPhysical
  # A MANAGED physical slot on the PRIMARY is the high availability slot
  # that an active streaming standby consumes.
  if onPrimary:
    return srPrimaryHA
  # A MANAGED physical slot on a STANDBY is the SYNCHRONIZED copy of the
  # primary high availability slot. The operator maintains it for a
  # potential promotion, and no local WAL sender consumes it.
  srStandbyHA

proc `$`*(relationship: SlotRelationship): string =
  ## The stable name of a slot relationship.
  case relationship
  of srUnknown: "UNKNOWN"
  of srPrimaryHA: "PRIMARY_HA"
  of srStandbyHA: "STANDBY_HA"
  of srExternalPhysical: "EXTERNAL_PHYSICAL"
  of srLogical: "LOGICAL"
