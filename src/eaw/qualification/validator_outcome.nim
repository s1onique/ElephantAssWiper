## The outcome of an invocation of the qualification validator.
##
## The predecessor reduced the result of the validator to a BOOLEAN: the
## receipt was REJECTED or it was not. A validator that TIMED OUT, that
## could not be launched, or that exceeded its output bound produced the
## same false value as a validator that ACCEPTED the receipt, and the
## positive control read the absence of a rejection as an ACCEPTANCE.
##
## The outcome is therefore a THREE-VALUED enumeration:
##
##  * ``voAccepted``   the validator COMPLETED and accepted the receipt;
##  * ``voRejected``   the validator COMPLETED and rejected the receipt;
##  * ``voUnavailable`` the validator did NOT complete. It neither accepted
##                      nor rejected the receipt, and it can never satisfy
##                      a positive control.
##
## The DEFAULT of the enumeration is ``voUnavailable``. An enum field that
## was never assigned holds the FIRST member, and an unavailable validator
## must never be mistaken for an acceptance (W3).
##
## The module is PURE: it classifies OBSERVED facts and performs no I/O.

type
  ValidatorOutcome* = enum
    ## The outcome of one invocation of the qualification validator.
    ##
    ## The DEFAULT is UNAVAILABLE. Nim zero-initialises an enum field, so
    ## the FIRST member is the value of an unconstructed outcome. The
    ## predecessor put ``voAccepted`` first, so a validator outcome that
    ## was never assigned defaulted to an ACCEPTANCE, and an unavailable
    ## validator satisfied a positive control (W3).
    voUnavailable
      ## The validator did not complete. It neither accepted nor rejected
      ## the receipt.
    voAccepted
      ## The validator completed with a successful exit status.
    voRejected
      ## The validator completed and rejected the receipt.

proc classifyValidatorOutcome*(completed: bool; exitCode: int):
                                 ValidatorOutcome =
  ## The outcome that the OBSERVED execution facts establish.
  ##
  ## A validator that did not COMPLETE is UNAVAILABLE, whatever its exit
  ## code says: the exit code of a terminated validator is not the verdict
  ## of the validation (D-R01 review).
  if not completed:
    return voUnavailable
  if exitCode == 0:
    voAccepted
  else:
    voRejected

proc isAcceptance*(outcome: ValidatorOutcome): bool =
  ## Whether the outcome is an ACCEPTANCE.
  ##
  ## Only a COMPLETED, successful invocation is an acceptance. An
  ## unavailable validator never satisfies a positive control.
  outcome == voAccepted

proc isRejection*(outcome: ValidatorOutcome): bool =
  ## Whether the outcome is an INTENTIONAL REJECTION.
  ##
  ## A validator that did not complete did not reject the receipt, and it
  ## must never be reported as a rejection either.
  outcome == voRejected

proc `$`*(outcome: ValidatorOutcome): string =
  ## The stable name of an outcome.
  case outcome
  of voAccepted: "ACCEPTED"
  of voRejected: "REJECTED"
  of voUnavailable: "UNAVAILABLE"
