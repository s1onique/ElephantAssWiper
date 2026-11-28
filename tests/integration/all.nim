## Integration test entry point for Elephant Ass Wiper.
##
## The adapter integration tests and the fixture-driven classification tests
## are executed in sequence. Both report their own executed witnesses.

import ./main
import ./fixtures_test

when isMainModule:
  let adapterFailures = runAdapterIntegrations()
  let fixtureFailures = runFixtureContracts()
  if adapterFailures + fixtureFailures > 0:
    quit(1)
  quit(0)
