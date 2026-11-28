# Elephant Ass Wiper - build and qualification entry points.
#
# `make check` is the single authoritative local and CI entry point.
#
# Every target works from a clean checkout. The Nimble tasks delegate to
# this Makefile, so there is exactly one qualification path (F11).

NIM ?= nim
BIN_DIR := bin
SRC_DIR := src
TESTS_DIR := tests
TOOLS_DIR := tools
NIMCACHE_DIR ?= $(CURDIR)/.nimcache

EVIDENCE_DIR := $(CURDIR)/.factory/evidence/ACT-EAW-M0-FOUNDATION-CORRECTION-01

.PHONY: all build test test-unit test-integration test-contract test-process \
        test-qualification helper lint receipt check clean

all: build

build:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/build
	$(NIM) c -d:release --hints:off --nimcache:$(NIMCACHE_DIR)/build --out:$(BIN_DIR)/eaw $(SRC_DIR)/eaw.nim

test: helper test-unit test-integration test-contract test-process test-qualification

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

test-process: helper
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/process
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/process --out:$(BIN_DIR)/test_process $(TESTS_DIR)/process/main.nim

# The qualification negative controls execute against isolated temporary
# subjects. They never modify the production tree (F09).
test-qualification:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/qualification
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/qualification --out:$(BIN_DIR)/test_qualification $(TESTS_DIR)/qualification/main.nim

lint:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/gates
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/gates --out:$(BIN_DIR)/gates $(TOOLS_DIR)/gates.nim

# The receipt is part of the qualification, not an optional follow-up. It
# binds the executed binaries and the qualification subject to their
# content, and it reconciles the executed witnesses with the mandatory
# registry (F08, F14, F15).
# The receipt runs the suites itself, against freshly built executables.
receipt:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/receipt
	$(NIM) c --hints:off --nimcache:$(NIMCACHE_DIR)/receipt --out:$(BIN_DIR)/receipt $(TOOLS_DIR)/receipt.nim
	$(BIN_DIR)/receipt

check: lint test receipt
	@echo "QUALIFICATION: PASS"

clean:
	rm -rf $(BIN_DIR)
	rm -rf $(NIMCACHE_DIR)
	rm -rf $(SRC_DIR)/nimcache
