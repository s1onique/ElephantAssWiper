version       = "0.1.0-dev"
author        = "ServiceMice Lab"
description   = "Elephant Ass Wiper: automated hygiene for CloudNativePG"
license       = "MIT"
srcDir        = "src"
bin           = @["eaw"]
binDir        = "bin"

requires "nim >= 2.0.0"

task build, "Build the eaw executable into bin/eaw":
  exec "nim c -d:release --out:bin/eaw src/eaw.nim"

task testUnit, "Run the pure domain unit tests":
  exec "nim c -r --hints:off --out:bin/test_unit tests/unit/main.nim"

task testIntegration, "Run the adapter and executable integration tests":
  exec "nim c -r --hints:off --out:bin/test_integration tests/integration/main.nim"

task testContract, "Run the CLI and observation-schema contract tests":
  exec "nim c -r --hints:off --out:bin/test_contract tests/contract/main.nim"

task gates, "Run the repository invariant gates":
  exec "nim c -r --hints:off --out:bin/gates tools/gates.nim"
