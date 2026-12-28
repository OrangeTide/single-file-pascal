# Makefile : build and test the ppng PNG loader, the pgif GIF loader, the plzw
# LZW codec, the pconfig settings reader, the pdata asset-directory locator, the
# phash SHA-256/MD5 unit, the pfontfind system-font locator, and the sdl3
# binding.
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

LZWUNIT  := plzw.pas
LTESTSRC := tests/test_plzw.pas
LTESTBIN := $(BUILD)/test_plzw
LFUZZSRC := tests/fuzz_plzw.pas
LFUZZBIN := $(BUILD)/fuzz_plzw

CFGUNIT  := pconfig.pas
CTESTSRC := tests/test_pconfig.pas
CTESTBIN := $(BUILD)/test_pconfig
CFUZZSRC := tests/fuzz_pconfig.pas
CFUZZBIN := $(BUILD)/fuzz_pconfig

DATUNIT  := pdata.pas
DTESTSRC := tests/test_pdata.pas
DTESTBIN := $(BUILD)/test_pdata

HUNIT    := phash.pas
HTESTSRC := tests/test_phash.pas
HTESTBIN := $(BUILD)/test_phash
HFUZZSRC := tests/fuzz_phash.pas
HFUZZBIN := $(BUILD)/fuzz_phash

FFUNIT   := pfontfind.pas
FTESTSRC := tests/test_pfontfind.pas
FTESTBIN := $(BUILD)/test_pfontfind

SDLUNIT  := sdl3.pas
SDLUTIL  := sdl3util.pas
SMOKESRC := tests/smoke_sdl3.pas
SMOKEBIN := $(BUILD)/smoke_sdl3

# FPC runtime checks: range, overflow, stack, object range, and assertions. The
# nearest FPC equivalent of a UBSan pass. ASan and UBSan proper instrument C and
# C++ through gcc or clang and do not apply to FPC-generated code; the memcheck
# target covers the memory-error side with valgrind. -gl adds line-number info so
# a failed check prints a backtrace.
RTFLAGS  := -gl -Cr -Co -Ct -CR -Sa

FUZZSEED ?= 1
FUZZITER ?= 500000

PNMSRC   := $(wildcard $(DATA)/*.ppm) $(wildcard $(DATA)/*.pgm)
STAMP    := $(DATA)/.generated

.PHONY: all test data leakcheck memcheck rtcheck fuzz fuzz-valgrind clean help

all: $(TESTBIN) $(GTESTBIN) $(LTESTBIN) $(CTESTBIN) $(DTESTBIN) $(HTESTBIN) $(FTESTBIN) $(SMOKEBIN)

$(TESTBIN): $(TESTSRC) $(UNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(TESTSRC)

# pgif uses plzw for its LZW decode, so the GIF suite depends on both units.
$(GTESTBIN): $(GTESTSRC) $(GIFUNIT) $(LZWUNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(GTESTSRC)

$(LTESTBIN): $(LTESTSRC) $(LZWUNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(LTESTSRC)

$(CTESTBIN): $(CTESTSRC) $(CFGUNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(CTESTSRC)

$(DTESTBIN): $(DTESTSRC) $(DATUNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(DTESTSRC)

$(HTESTBIN): $(HTESTSRC) $(HUNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(HTESTSRC)

$(FTESTBIN): $(FTESTSRC) $(FFUNIT) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(FTESTSRC)

# The sdl3 binding loads libSDL3 at run time, so it links nothing and compiles
# with no SDL3 present. The smoke runs the loader and skips if the library is
# absent, so it is safe to run everywhere.
$(SMOKEBIN): $(SMOKESRC) $(SDLUNIT) $(SDLUTIL) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(SMOKESRC)

$(BUILD):
	mkdir -p $(BUILD)

# Generate the PNG and GIF corpora from the committed PNM sources.
data: $(STAMP)
$(STAMP): tests/gen.sh $(PNMSRC)
	sh tests/gen.sh
	touch $@

# Build and run every test suite. The config suite parses in-memory text and a
# temp file, so it needs no corpus.
test: $(STAMP) $(TESTBIN) $(GTESTBIN) $(LTESTBIN) $(CTESTBIN) $(DTESTBIN) $(HTESTBIN) $(FTESTBIN) $(SMOKEBIN)
	$(TESTBIN) $(DATA)
	$(GTESTBIN) $(DATA)
	$(LTESTBIN)
	$(CTESTBIN)
	$(DTESTBIN)
	$(HTESTBIN)
	$(FTESTBIN)
	$(SMOKEBIN)

# Leak check using the Free Pascal heap trace unit (heaptrc). heaptrc ends with
# a line "<n> unfreed memory block(s) : <bytes>". Some builds print it only on a
# leak, others always (with n = 0), so match a nonzero count rather than the
# word alone, and fail if either suite leaks.
leakcheck: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(TESTSRC)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(GTESTSRC)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(LTESTSRC)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(CTESTSRC)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(DTESTSRC)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(HTESTSRC)
	$(FPC) $(FPCFLAGS) -gh -gl -FU$(BUILD) -FE$(BUILD) $(FTESTSRC)
	@out="$$($(TESTBIN) $(DATA) 2>&1; $(GTESTBIN) $(DATA) 2>&1; $(LTESTBIN) 2>&1; $(CTESTBIN) 2>&1; $(DTESTBIN) 2>&1; $(HTESTBIN) 2>&1; $(FTESTBIN) 2>&1)"; \
	  echo "$$out"; \
	  if echo "$$out" | grep -qE '[1-9][0-9]* unfreed memory block'; then \
	    echo 'FAIL: heaptrc reported unfreed memory'; exit 1; \
	  fi; \
	  echo 'leakcheck: no unfreed blocks'

# Deeper leak and memory-error check using valgrind on the plain binaries.
memcheck: $(STAMP) $(TESTBIN) $(GTESTBIN) $(LTESTBIN) $(CTESTBIN) $(DTESTBIN) $(HTESTBIN) $(FTESTBIN)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(TESTBIN) $(DATA)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(GTESTBIN) $(DATA)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(LTESTBIN)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(CTESTBIN)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(DTESTBIN)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(HTESTBIN)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(FTESTBIN)

# Build each suite with the runtime checks on, in a separate output dir so the
# checked units never mix with the plain ones, then run them.
rtcheck: $(STAMP) | $(BUILD)
	mkdir -p $(BUILD)/rt
	$(FPC) $(FPCFLAGS) $(RTFLAGS) -FU$(BUILD)/rt -FE$(BUILD)/rt $(TESTSRC)
	$(FPC) $(FPCFLAGS) $(RTFLAGS) -FU$(BUILD)/rt -FE$(BUILD)/rt $(GTESTSRC)
	$(FPC) $(FPCFLAGS) $(RTFLAGS) -FU$(BUILD)/rt -FE$(BUILD)/rt $(LTESTSRC)
	$(FPC) $(FPCFLAGS) $(RTFLAGS) -FU$(BUILD)/rt -FE$(BUILD)/rt $(CTESTSRC)
	$(FPC) $(FPCFLAGS) $(RTFLAGS) -FU$(BUILD)/rt -FE$(BUILD)/rt $(DTESTSRC)
	$(FPC) $(FPCFLAGS) $(RTFLAGS) -FU$(BUILD)/rt -FE$(BUILD)/rt $(HTESTSRC)
	$(FPC) $(FPCFLAGS) $(RTFLAGS) -FU$(BUILD)/rt -FE$(BUILD)/rt $(FTESTSRC)
	$(BUILD)/rt/test_ppng $(DATA)
	$(BUILD)/rt/test_pgif $(DATA)
	$(BUILD)/rt/test_plzw
	$(BUILD)/rt/test_pconfig
	$(BUILD)/rt/test_pdata
	$(BUILD)/rt/test_phash
	$(BUILD)/rt/test_pfontfind

# Mutation fuzzers. Deterministic: override FUZZSEED and FUZZITER to vary or
# extend a run. A failure reproduces by rerunning with the same values.
fuzz: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(FUZZSRC)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(GFUZZSRC)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(LFUZZSRC)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(CFUZZSRC)
	$(FPC) $(FPCFLAGS) -FU$(BUILD) -FE$(BUILD) $(HFUZZSRC)
	$(FUZZBIN) $(FUZZSEED) $(FUZZITER) $(DATA)
	$(GFUZZBIN) $(FUZZSEED) $(FUZZITER) $(DATA)
	$(LFUZZBIN) $(FUZZSEED) $(FUZZITER)
	$(CFUZZBIN) $(FUZZSEED) $(FUZZITER)
	$(HFUZZBIN) $(FUZZSEED) $(FUZZITER)

# Fuzz under valgrind to catch invalid reads/writes and leaks that do not
# crash. Fewer iterations, since valgrind is far slower.
fuzz-valgrind: $(STAMP) | $(BUILD)
	$(FPC) $(FPCFLAGS) -gl -FU$(BUILD) -FE$(BUILD) $(FUZZSRC)
	$(FPC) $(FPCFLAGS) -gl -FU$(BUILD) -FE$(BUILD) $(GFUZZSRC)
	$(FPC) $(FPCFLAGS) -gl -FU$(BUILD) -FE$(BUILD) $(LFUZZSRC)
	$(FPC) $(FPCFLAGS) -gl -FU$(BUILD) -FE$(BUILD) $(CFUZZSRC)
	$(FPC) $(FPCFLAGS) -gl -FU$(BUILD) -FE$(BUILD) $(HFUZZSRC)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(FUZZBIN) $(FUZZSEED) 5000 $(DATA)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(GFUZZBIN) $(FUZZSEED) 5000 $(DATA)
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(LFUZZBIN) $(FUZZSEED) 5000
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(CFUZZBIN) $(FUZZSEED) 5000
	valgrind --error-exitcode=1 --leak-check=full --errors-for-leak-kinds=all \
	  $(HFUZZBIN) $(FUZZSEED) 5000

clean:
	rm -rf $(BUILD)
	rm -f $(DATA)/*.png $(DATA)/*.gif $(STAMP)

help:
	@echo 'Targets:'
	@echo '  all        build the test programs (default)'
	@echo '  data       generate the PNG and GIF corpora from PNM sources'
	@echo '  test       build and run the test suites'
	@echo '  leakcheck  run the suites built with FPC heaptrc leak detection'
	@echo '  memcheck   run the suites under valgrind'
	@echo '  rtcheck    run the suites with FPC range/overflow/stack checks'
	@echo '  fuzz       mutation-fuzz the parsers (FUZZSEED, FUZZITER)'
	@echo '  fuzz-valgrind  fuzz under valgrind for memory errors and leaks'
	@echo '  clean      remove build output and generated corpora'
