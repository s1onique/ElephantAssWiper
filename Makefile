# Elephant Ass Wiper - build and qualification entry points.
#
# `make check` is the single authoritative local and CI entry point.
#
# Every target works from a clean checkout. The Nimble tasks delegate to
# this Makefile, so there is exactly one qualification path (F11).
#
# The qualification sequence is owned by ONE target. The receipt generator
# builds the executables, executes the suites and publishes the receipt, so
# the receipt can never execute a binary whose provenance it cannot
# establish (R03). The prerequisites of `check` therefore run SERIALLY:
# a parallel Make would otherwise race the receipt against the compilation.

NIM ?= nim
BIN_DIR := bin
SRC_DIR := src
TESTS_DIR := tests
TOOLS_DIR := tools
NIMCACHE_DIR ?= $(CURDIR)/.nimcache

EVIDENCE_DIR := $(CURDIR)/build/evidence
# The promotion target is EXPLICIT and NEVER points at a historical ACT.
# An ordinary run must never overwrite the committed evidence of a
# predecessor (R11, M1-F15).
PROMOTED_RECEIPT ?= $(CURDIR)/.factory/evidence/ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01/amendment-c/07-qualification-receipt.json

.PHONY: all build test test-unit test-integration test-contract test-process \
        test-telemetry test-qualification helper watchdog probe tls-probe lint receipt \
        check check-receipt clean promote-receipt

all: build

build:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/build
	$(NIM) c -d:release --hints:off --nimcache:$(NIMCACHE_DIR)/build --out:$(BIN_DIR)/eaw $(SRC_DIR)/eaw.nim

test: helper test-unit test-integration test-contract test-process test-telemetry test-qualification

test-unit:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/unit
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/unit --out:$(BIN_DIR)/test_unit $(TESTS_DIR)/unit/main.nim

test-integration:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/integration
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/integration --out:$(BIN_DIR)/test_integration $(TESTS_DIR)/integration/all.nim

test-contract: build
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/contract
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/contract --out:$(BIN_DIR)/test_contract $(TESTS_DIR)/contract/all.nim

# The deterministic helper executable. The integration and the process
# suites both need it, so it is built first.
helper:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/process
	$(NIM) c --hints:off --nimcache:$(NIMCACHE_DIR)/process --out:$(BIN_DIR)/proc_helper $(TESTS_DIR)/support/proc_helper.nim

# The independent supervisor. It supervises the process qualification from
# OUTSIDE the runner under test, so a defect in the runner cannot disable
# the supervision (R06).
watchdog:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/watchdog
	$(NIM) c --hints:off --nimcache:$(NIMCACHE_DIR)/watchdog --out:$(BIN_DIR)/watchdog $(TESTS_DIR)/support/watchdog.nim

# The dedicated scenario process. It invokes the production runner and
# serialises its real result, so that the independent supervisor owns the
# lifetime of the process that runs the runner (B02).
probe:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/process
	$(NIM) c --hints:off --nimcache:$(NIMCACHE_DIR)/process --out:$(BIN_DIR)/runner_probe $(TESTS_DIR)/support/runner_probe.nim

test-process: helper watchdog probe
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/process
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/process --out:$(BIN_DIR)/test_process $(TESTS_DIR)/process/main.nim

# The TLS probe. It is a SEPARATE executable, because the local TLS
# server is a subprocess that the probe owns: when the probe exits, the
# server is terminated with it (R07).
tls-probe:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/tlsprobe
	$(NIM) c --hints:off --nimcache:$(NIMCACHE_DIR)/tlsprobe --out:$(BIN_DIR)/tls_probe $(TESTS_DIR)/support/tls_probe.nim

# The M1 functional qualification. It exercises the Prometheus exposition
# parser, the metrics acquisition and the diagnostic assessment.
test-telemetry: tls-probe
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/telemetry
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/telemetry --out:$(BIN_DIR)/test_telemetry $(TESTS_DIR)/telemetry/main.nim

# The qualification negative controls execute against isolated temporary
# subjects. They never modify the production tree (F09).
test-qualification: helper watchdog
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/qualification
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/qualification --out:$(BIN_DIR)/test_qualification $(TESTS_DIR)/qualification/main.nim

lint:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/gates
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/gates --out:$(BIN_DIR)/gates $(TOOLS_DIR)/gates.nim

# The CI gate. It applies the PRODUCTION gate rules to the qualification
# receipt, so that the continuous integration never interprets the
# qualification with its own rules (R04, R05).
ci-gate:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/cigate
	$(NIM) c --hints:off --nimcache:$(NIMCACHE_DIR)/cigate --out:$(BIN_DIR)/ci_gate $(TOOLS_DIR)/ci_gate.nim

# The receipt is part of the qualification, not an optional follow-up.
#
# The receipt generator OWNS the complete sequence: it freezes the
# qualification inputs, builds every executable from them, records the
# executable identities, executes every mandatory suite, validates the
# actual execution records, rechecks the subject and the executable
# identities, and only then publishes the receipt (R03).
#
# The ordinary output goes into the ignored build/evidence directory. The
# committed historical evidence is never overwritten by an ordinary run
# (R11). Use `make promote-receipt` to publish it deliberately.
receipt:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/receipt $(EVIDENCE_DIR)
	$(NIM) c --hints:off --nimcache:$(NIMCACHE_DIR)/receipt --out:$(BIN_DIR)/receipt $(TOOLS_DIR)/receipt.nim
	$(BIN_DIR)/receipt

# Publishes the last ordinary receipt into the committed evidence. It is an
# explicit act, never a side effect of `make check` (R11).
promote-receipt:
	@mkdir -p $(dir $(PROMOTED_RECEIPT))
	cp $(EVIDENCE_DIR)/receipt.json $(PROMOTED_RECEIPT)
	@echo "receipt promoted: $(PROMOTED_RECEIPT)"

# The authoritative gate. The prerequisites run in sequence, so the receipt
# never races the compilation (R03).
check: lint
	@$(MAKE) --no-print-directory test
	@$(MAKE) --no-print-directory receipt
	@echo "QUALIFICATION: PASS"

# The receipt mutation controls against the GENUINE receipt.
#
# The controls exercise the RC01 to RC16 mutations against the receipt
# that `make check` actually produced, and they invoke the PRODUCTION CI
# executable to do it. The predecessor manufactured the execution records
# programmatically, so the controls exercised a SYNTHETIC receipt and
# established nothing about the real one (B-R03).
#
# The target therefore runs AFTER the qualification:
#
#   make clean
#   make check
#   make check-receipt
check-receipt: ci-gate
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/receiptcontrols
	$(NIM) c --hints:off --nimcache:$(NIMCACHE_DIR)/receiptcontrols \
	  --out:$(BIN_DIR)/receipt_controls $(TOOLS_DIR)/receipt_controls.nim
	$(BIN_DIR)/receipt_controls

clean:
	rm -rf $(BIN_DIR)
	rm -rf $(NIMCACHE_DIR)
	rm -rf $(SRC_DIR)/nimcache
