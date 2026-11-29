## Lease freshness evaluation for Elephant Ass Wiper.
##
## Pure domain module. It reads NO clock: the observation time is an INPUT,
## never fetched. The evaluation of a Lease therefore depends only on the
## observed timestamps and on the supplied observation time (B05).
##
## The primary Lease of a CNPG Cluster carries a ``spec.renewTime`` and a
## ``spec.leaseDurationSeconds``. The Lease is FRESH while the observation
## time lies before the renew time plus the duration, and it is EXPIRED
## afterwards. An expired Lease does not establish a primary identity, so
## the freshness must be evaluated and not merely recorded (B05).

import std/[times, strutils]

type
  LeaseTimeOutcome* = enum
    ## The result of the freshness evaluation.
    ltoFresh
      ## The Lease was still valid at the observation time.
    ltoExpired
      ## The Lease had already expired at the observation time.
    ltoMalformed
      ## The timestamps could not be interpreted. That is unknown evidence,
      ## never a fresh Lease.
    ltoUndetermined
      ## A required input was missing, so the freshness is not established.

proc parseRfc3339(text: string): (bool, DateTime) =
  ## Parses an RFC3339 timestamp into an absolute UTC instant.
  ##
  ## The result is (ok, instant). A timestamp that cannot be parsed is
  ## malformed evidence, never a fresh reading (B05).
  ##
  ## The Kubernetes timestamps carry a FRACTIONAL SECOND part and a ``Z``
  ## suffix, e.g. ``2026-01-01T00:00:00.123456Z``. The predecessor tried
  ## only the two WHOLE SECOND formats, so every fractional timestamp was
  ## reported as MALFORMED, and a Lease with a fractional renew time was
  ## therefore never fresh (B-R09).
  let trimmed = text.strip()
  if trimmed.len == 0:
    return (false, default(DateTime))
  # The formats are tried in the order of their specificity. The
  # fractional format is tried FIRST, because the whole second format
  # does not accept a fractional part at all.
  for format in ["yyyy-MM-dd'T'HH:mm:ss'Z'",
                 "yyyy-MM-dd'T'HH:mm:sszzz'Z'",
                 "yyyy-MM-dd'T'HH:mm:ss'.'fff'Z'",
                 "yyyy-MM-dd'T'HH:mm:ss'.'ffffff'Z'",
                 "yyyy-MM-dd'T'HH:mm:ss",
                 "yyyy-MM-dd'T'HH:mm:sszzz"]:
    try:
      let parsed = parse(trimmed, format, utc())
      return (true, parsed)
    except ValueError:
      discard
  # The fractional part is parsed explicitly as a LAST resort. The number
  # of fractional digits is arbitrary in RFC3339, and the standard
  # library accepts a fixed set of formats only.
  let fraction = trimmed.find('.')
  if fraction >= 0:
    var digits = 0
    var index = fraction + 1
    while index < trimmed.len and trimmed[index].isDigit:
      inc digits
      inc index
    if digits > 0 and index < trimmed.len and trimmed[index] == 'Z':
      let whole = trimmed[0 ..< fraction] & "Z"
      try:
        let parsed = parse(whole, "yyyy-MM-dd'T'HH:mm:ss'Z'", utc())
        return (true, parsed)
      except ValueError:
        discard
  (false, default(DateTime))

proc evaluateLeaseFreshness*(renewTime: string; durationSeconds: int;
                             observedAtUnix: int64): LeaseTimeOutcome =
  ## Evaluates whether a Lease was fresh at the observation time.
  ##
  ## The observation time is an INPUT: the domain never reads a clock
  ## (B05). A missing duration, a malformed timestamp or a missing
  ## observation time leave the freshness undetermined, and an undetermined
  ## freshness is never reported as fresh.
  if renewTime.len == 0 or durationSeconds <= 0 or observedAtUnix <= 0:
    return ltoUndetermined
  let (ok, renew) = parseRfc3339(renewTime)
  if not ok:
    return ltoMalformed
  let expires = renew + initDuration(seconds = durationSeconds)
  if observedAtUnix >= expires.toTime.toUnix:
    return ltoExpired
  ltoFresh

proc leaseExpiryUnix*(renewTime: string; durationSeconds: int): int64 =
  ## The absolute expiry of a Lease, or zero when it cannot be computed.
  if renewTime.len == 0 or durationSeconds <= 0:
    return 0
  let (ok, renew) = parseRfc3339(renewTime)
  if not ok:
    return 0
  (renew + initDuration(seconds = durationSeconds)).toTime.toUnix

proc `$`*(outcome: LeaseTimeOutcome): string =
  case outcome
  of ltoFresh: "fresh"
  of ltoExpired: "expired"
  of ltoMalformed: "malformed"
  of ltoUndetermined: "undetermined"
