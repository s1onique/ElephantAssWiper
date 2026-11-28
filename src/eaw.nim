## Elephant Ass Wiper.
##
## A small, extensible, lifecycle-aware CloudNativePG diagnostic utility.
## This ACT delivers a read-only CLI over a pure, independently testable
## domain model.

import std/os
import ./eaw/cli

when isMainModule:
  quit(cli.main(commandLineParams()))
