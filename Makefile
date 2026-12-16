# Makefile : build and test the ppng PNG loader.
# SPDX-License-Identifier: Unlicense OR CC0-1.0

FPC      ?= fpc
FPCFLAGS ?= -Mobjfpc -Sh -O2 -vw -Fu.
BUILD    := build
DATA     := tests/data

UNIT     := ppng.pas
TESTSRC  := tests/test_ppng.pas
TESTBIN  := $(BUILD)/test_ppng
FUZZSRC  := tests/fuzz_ppng.pas
FUZZBIN  := $(BUILD)/fuzz_ppng

FUZZSEED ?= 1
FUZZITER ?= 500000

PNMSRC   := $(wildcard $(DATA)/*.ppm) $(wildcard $(DATA)/*.pgm)
STAMP    := $(DATA)/.generated

.PHONY: all test data leakcheck memcheck fuzz fuzz-valgrind clean help

all: $(TESTBIN)

$(TESTBIN): $(TESTSRC) $(UNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(TESTSRC)

$(BUILD):
	mkdir -p $(BUILD)

# Generate the PNG corpus from the committed PNM sources.
data: $(STAMP)
$(STAMP): tests/gen.sh $(PNMSRC)
	sh tests/gen.sh
	touch $@

# Build and run the test suite.
test: $(STAMP) $(TESTBIN)
	$(TESTBIN) $(DATA)

# Leak check using the Free Pascal heap trace unit (heaptrc). heaptrc stays
# silent on a clean run and reports "unfreed" blocks otherwise, so fail if the
# report mentions any.
leakcheck: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(TESTSRC)
	@out="$$($(TESTBIN) $(DATA) 2>&1)"; echo "$$out"; \
	  if echo "$$out" | grep -q unfreed; then \
	    echo 'FAIL: heaptrc reported unfreed memory'; exit 1; \
	  fi; \
	  echo 'leakcheck: no unfreed blocks'

# Deeper leak and memory-error check using valgrind on the plain binary.
memcheck: $(STAMP) $(TESTBIN)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(TESTBIN) $(DATA)

# Mutation fuzzer. Deterministic: override FUZZSEED and FUZZITER to vary or
# extend a run. A failure reproduces by rerunning with the same values.
fuzz: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(FUZZSRC)
	$(FUZZBIN) $(FUZZSEED) $(FUZZITER) $(DATA)

# Fuzz under valgrind to catch invalid reads/writes and leaks that do not
# crash. Fewer iterations, since valgrind is far slower.
fuzz-valgrind: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -gl -FU$(BUILD) -FE$(BUILD) $(FUZZSRC)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(FUZZBIN) $(FUZZSEED) 5000 $(DATA)

clean:
	rm -rf $(BUILD)
	rm -f $(DATA)/*.png $(STAMP)

help:
	@echo 'Targets:'
	@echo '  all        build the test program (default)'
	@echo '  data       generate the PNG test corpus from PNM sources'
	@echo '  test       build and run the test suite'
	@echo '  leakcheck  run the suite built with FPC heaptrc leak detection'
	@echo '  memcheck   run the suite under valgrind'
	@echo '  fuzz       mutation-fuzz the decoder (FUZZSEED, FUZZITER)'
	@echo '  fuzz-valgrind  fuzz under valgrind for memory errors and leaks'
	@echo '  clean      remove build output and generated PNGs'
