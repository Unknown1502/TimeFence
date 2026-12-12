CC ?= cc
CFLAGS ?= -std=c11 -O1 -g -Wall -Wextra -Wpedantic -Werror -Wconversion -Wshadow \
          -Wstrict-prototypes -Wmissing-prototypes
SAN ?= -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
CPPFLAGS += -Iinclude

BUILD := build
CORE := src/core/budget.c src/core/acct.c src/core/config.c src/core/governor.c src/common/utils.c
TEST := $(BUILD)/test_governor

.PHONY: all test mutation replay clean
all: $(TEST)

$(BUILD):
	mkdir -p $@

$(TEST): tests/test_governor.c tests/tf_test.h $(CORE) $(wildcard include/timefence/*.h) | $(BUILD)
	$(CC) $(CPPFLAGS) $(CFLAGS) -Wno-missing-prototypes $(SAN) -o $@ tests/test_governor.c $(CORE)

test: $(TEST)
	mkdir -p results
	./$(TEST) > results/unit_test.log 2>&1
	cat results/unit_test.log

mutation:
	mkdir -p results
	python3 tests/test_mutation.py > results/mutation_test.log 2>&1
	cat results/mutation_test.log

replay:
	mkdir -p results
	python3 tests/replay_s1.py > results/host_replay.txt 2>&1
	cat results/host_replay.txt

clean:
	rm -rf $(BUILD)
