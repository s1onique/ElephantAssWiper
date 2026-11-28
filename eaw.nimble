version       = "0.1.0-dev"
author        = "ServiceMice Lab"
description   = "Elephant Ass Wiper: automated hygiene for CloudNativePG"
license       = "MIT"
srcDir        = "src"
bin           = @["eaw"]
binDir        = "bin"

requires "nim >= 2.0.0"

# Every task delegates to the Makefile, so there is exactly one
# qualification path. A Nimble task that ran a different suite entry point
# could certify something that `make check` never executed (F11).

task build, "Build the eaw executable into bin/eaw":
  exec "make build"

task test, "Run the complete offline qualification":
  exec "make check"

task testUnit, "Run the pure domain unit tests":
  exec "make test-unit"

task testIntegration, "Run the adapter and executable integration tests":
  exec "make test-integration"

task testContract, "Run the CLI and observation-schema contract tests":
  exec "make test-contract"

task testProcess, "Run the bounded process runner qualification":
  exec "make test-process"

task testQualification, "Run the qualification authority witnesses":
  exec "make test-qualification"

task gates, "Run the repository invariant gates":
  exec "make lint"

task receipt, "Generate the authoritative qualification receipt":
  exec "make receipt"
