## Contract test entry point for Elephant Ass Wiper.
##
## The CLI contracts and the repository gate contracts are executed in
## sequence. Both report their own executed witnesses.

import ./main
import ./gates_test

when isMainModule:
  let cliFailures = runCliContracts()
  let gateFailures = runGateContracts()
  if cliFailures + gateFailures > 0:
    quit(1)
  quit(0)
