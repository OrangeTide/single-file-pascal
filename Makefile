# Makefile : build and test the ppng PNG loader and the pgif GIF loader.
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

GIFUNIT  := pgif.pas
GTESTSRC := tests/test_pgif.pas
GTESTBIN := $(BUILD)/test_pgif
GFUZZSRC := tests/fuzz_pgif.pas
GFUZZBIN := $(BUILD)/fuzz_pgif

FUZZSEED ?= 1
FUZZITER ?= 500000

PNMSRC   := $(wildcard $(DATA)/*.ppm) $(wildcard $(DATA)/*.pgm)
STAMP    := $(DATA)/.generated

.PHONY: all test data leakcheck memcheck fuzz fuzz-valgrind clean help

all: $(TESTBIN) $(GTESTBIN)

$(TESTBIN): $(TESTSRC) $(UNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(TESTSRC)

$(GTESTBIN): $(GTESTSRC) $(GIFUNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(GTESTSRC)

$(BUILD):
	mkdir -p $(BUILD)

# Generate the PNG and GIF corpora from the committed PNM sources.
data: $(STAMP)
$(STAMP): tests/gen.sh $(PNMSRC)
	sh tests/gen.sh
	touch $@

# Build and run both test suites.
test: $(STAMP) $(TESTBIN) $(GTESTBIN)
	$(TESTBIN) $(DATA)
	$(GTESTBIN) $(DATA)

# Leak check using the Free Pascal heap trace unit (heaptrc). heaptrc reports
# "unfreed" blocks when any leak, so fail if either suite's report mentions any.
leakcheck: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(TESTSRC)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(GTESTSRC)
	@out="$$($(TESTBIN) $(DATA) 2>&1; $(GTESTBIN) $(DATA) 2>&1)"; echo "$$out"; \
	  if echo "$$out" | grep -q unfreed; then \
	    echo 'FAIL: heaptrc reported unfreed memory'; exit 1; \
	  fi; \
	  echo 'leakcheck: no unfreed blocks'

# Deeper leak and memory-error check using valgrind on the plain binaries.
memcheck: $(STAMP) $(TESTBIN) $(GTESTBIN)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(TESTBIN) $(DATA)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(GTESTBIN) $(DATA)

# Mutation fuzzers. Deterministic: override FUZZSEED and FUZZITER to vary or
# extend a run. A failure reproduces by rerunning with the same values.
fuzz: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(FUZZSRC)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(GFUZZSRC)
	$(FUZZBIN) $(FUZZSEED) $(FUZZITER) $(DATA)
	$(GFUZZBIN) $(FUZZSEED) $(FUZZITER) $(DATA)

# Fuzz under valgrind to catch invalid reads/writes and leaks that do not
# crash. Fewer iterations, since valgrind is far slower.
fuzz-valgrind: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -gl -FU$(BUILD) -FE$(BUILD) $(FUZZSRC)
	$(FPC) $(FPCFLAGS) -gl -FU$(BUILD) -FE$(BUILD) $(GFUZZSRC)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(FUZZBIN) $(FUZZSEED) 5000 $(DATA)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(GFUZZBIN) $(FUZZSEED) 5000 $(DATA)

clean:
	rm -rf $(BUILD)
	rm -f $(DATA)/*.png $(DATA)/*.gif $(STAMP)

help:
	@echo 'Targets:'
	@echo '  all        build both test programs (default)'
	@echo '  data       generate the PNG and GIF corpora from PNM sources'
	@echo '  test       build and run both test suites'
	@echo '  leakcheck  run the suites built with FPC heaptrc leak detection'
	@echo '  memcheck   run the suites under valgrind'
	@echo '  fuzz       mutation-fuzz both decoders (FUZZSEED, FUZZITER)'
	@echo '  fuzz-valgrind  fuzz under valgrind for memory errors and leaks'
	@echo '  clean      remove build output and generated corpora'
