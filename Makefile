# Makefile : build and test the ppng PNG loader.
# SPDX-License-Identifier: Unlicense OR CC0-1.0

FPC      ?= fpc
FPCFLAGS ?= -Mobjfpc -Sh -O2 -vw -Fu.
BUILD    := build
DATA     := tests/data

UNIT     := ppng.pas
TESTSRC  := tests/test_ppng.pas
TESTBIN  := $(BUILD)/test_ppng

PNMSRC   := $(wildcard $(DATA)/*.ppm) $(wildcard $(DATA)/*.pgm)
STAMP    := $(DATA)/.generated

.PHONY: all test data leakcheck memcheck clean help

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
	@echo '  clean      remove build output and generated PNGs'
