## The witness type of the Elephant Ass Wiper qualification registry.
##
## The type lives in its own module, so that the registry families can be
## split across several files without a circular import. The registry
## remains the single source of truth: every family contributes to the
## same list, and the list is what the qualification compares against the
## structured execution records (F08).

type
  MandatoryWitness* = object
    ## One mandatory qualification obligation.
    id*: string
    suite*: string
    description*: string
    caseId*: string
      ## The stable identity of the test case that executes the obligation.

const
  WitnessSchemaVersion* = "eaw.witness/v1"
    ## The schema version of the structured execution record.
