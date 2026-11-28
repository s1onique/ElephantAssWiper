# Elephant Ass Wiper - build and qualification entry points.
#
# `make check` is the single authoritative local and CI entry point.

NIM ?= nim
BIN_DIR := bin
SRC_DIR := src
TESTS_DIR := tests
NIMCACHE_DIR ?= $(CURDIR)/.nimcache

.PHONY: all build test test-unit test-integration test-contract lint check clean

all: build

build:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/build
	$(NIM) c -d:release --nimcache:$(NIMCACHE_DIR)/build --out:$(BIN_DIR)/eaw $(SRC_DIR)/eaw.nim

test: test-unit test-integration test-contract

test-unit:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/unit
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/unit --out:$(BIN_DIR)/test_unit $(TESTS_DIR)/unit/main.nim

test-integration:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/integration
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/integration --out:$(BIN_DIR)/test_integration $(TESTS_DIR)/integration/all.nim

test-contract: build
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/contract
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/contract --out:$(BIN_DIR)/test_contract $(TESTS_DIR)/contract/all.nim

lint:
	@mkdir -p $(BIN_DIR) $(NIMCACHE_DIR)/gates
	$(NIM) c -r --hints:off --nimcache:$(NIMCACHE_DIR)/gates --out:$(BIN_DIR)/gates tools/gates.nim

check: lint test
	@echo "QUALIFICATION: PASS"

clean:
	rm -rf $(BIN_DIR)
	rm -rf $(NIMCACHE_DIR)
	rm -rf $(SRC_DIR)/nimcache
