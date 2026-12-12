# TimeFence host build: pure-C core + unit tests. Runs on Linux/WSL with any C11 compiler.
# A passing host build proves the portable accounting logic only. It says nothing about
# QNX behaviour. QNX target code is built by scripts/build_qnx.sh with qcc.
#
#   make test          build and run host unit tests (ASan + UBSan)
#   make test SAN=     same, without sanitizers
#   make clean

CC      ?= cc
CFLAGS  ?= -std=c11 -O1 -g -Wall -Wextra -Wpedantic -Werror -Wconversion -Wshadow \
           -Wstrict-prototypes -Wmissing-prototypes
SAN     ?= -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
CPPFLAGS += -Iinclude

BUILD    := build/host
CORE_SRC := src/core/budget.c src/core/acct.c src/core/config.c src/core/governor.c src/common/utils.c
CORE_HDR := $(wildcard include/timefence/*.h)
TESTS    := $(BUILD)/test_budget $(BUILD)/test_acct $(BUILD)/test_config $(BUILD)/test_parser_audit $(BUILD)/test_properties \
            $(BUILD)/test_spike_criteria $(BUILD)/test_governor

.PHONY: test build-tests fuzz clean sim
build-tests: $(TESTS)

test: $(TESTS) $(BUILD)/sim_enforcement
	@set -e; for t in $(TESTS); do ./$$t; done; ./$(BUILD)/sim_enforcement --selftest; echo "ALL HOST TESTS PASSED"

# Deterministic enforcement-latency MODEL: the real governor core + a simulated scheduler and timer-delivery model.
# `make sim` prints the full table (see results/qnx-gate/2026-12-10_product_rc1/s1_s2_root_cause_analysis.md).
$(BUILD)/sim_enforcement: tests/host/sim_enforcement.c $(CORE_SRC) $(CORE_HDR) | $(BUILD)
	$(CC) $(CPPFLAGS) $(CFLAGS) -Wno-missing-prototypes $(SAN) -o $@ $< $(CORE_SRC)

sim: $(BUILD)/sim_enforcement
	./$(BUILD)/sim_enforcement

$(BUILD)/test_%: tests/host/test_%.c tests/host/tf_test.h tests/spike/spike_criteria.h $(CORE_SRC) $(CORE_HDR) | $(BUILD)
	$(CC) $(CPPFLAGS) $(CFLAGS) -Wno-missing-prototypes $(SAN) -o $@ $< $(CORE_SRC)

# Longer randomised run: make fuzz FUZZ_ITERS=5000000 FUZZ_SEED=1  (see tests/host/test_properties.c).
FUZZ_ITERS ?= 2000000
FUZZ_SEED  ?= 20261208
fuzz: $(BUILD)/test_properties
	TF_FUZZ_ITERS=$(FUZZ_ITERS) TF_FUZZ_SEED=$(FUZZ_SEED) ./$(BUILD)/test_properties

$(BUILD):
	mkdir -p $@

clean:
	rm -rf build
