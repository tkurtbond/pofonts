# pofonts -- reading OpenType, TrueType and CFF fonts, for poc, the
# Peaseblossom Oberon Compiler. See AGENTS.md; adapted from pounix's
# GNUmakefile.
#
# The library pofonts is built in $(LIBDIR). It is pure Oberon and links
# nothing beyond poc's runtime, so neither the library nor a program using
# it needs flags. The tests take the library from there, so they test this
# checkout and what make install would install.
#
# poc writes each module's .sym, .ll and .o, and the programs, into $(BUILD).
# Every program writes the files of the modules it compiles into the same
# $(BUILD), so make must not build two at once.
#
# make test builds each test, test/<Name>Test.Mod, runs it in
# $(BUILD)/test (where it reads ../../test/fonts and writes its files),
# and compares its standard output with test/<Name>Test.expected. A test
# fails if it exits with a status other than 0, writes to standard error,
# or prints a line beginning "FAIL".
#
# make install installs the library in $(POCLIBDIR), ~/.local/lib/poc by
# default, with and without debug information, under -OC, the only size
# model the library supports. poc puts each in <triple>/<variant>/ there.

POC      ?= poc
PREFIX ?= $(HOME)/.local
POCLIBDIR ?= $(PREFIX)/lib/poc
# The size model: -OC only, as in pounix and the programs that use it.
POCFLAGS := -OC
MODELS := OC
VARIANTS := $(MODELS) $(addsuffix -g,$(MODELS))

# An installed library on POC_LIBRARY_PATH would be taken in place of this
# checkout's source, or would stop the build if another poc wrote it.
unexport POC_LIBRARY_PATH

BUILD := build
LIBDIR := $(BUILD)/lib

LIBRARY := pofonts
# The library's modules, in import order.
LIBMODS := OpenTypeAgl OpenTypeCff OpenType OpenTypeSubset OpenTypePS

# $(call variant-flags,<variant>) gives poc's flags for a variant: OC-g gives
# -OC -g.
variant-flags = -$(firstword $(subst -, ,$(1))) $(if $(filter %-g,$(1)),-g)

# A library records the poc that built it, and another poc refuses it, so
# each library depends on poc itself.
POCBIN := $(shell command -v $(POC))
# Where a program finds pofonts: this checkout's library, so an installed
# pofonts is never taken in its place.
LIBPATH := -library-path $(LIBDIR)

LIBSRC := $(LIBMODS:%=src/%.Mod)
TESTS := $(patsubst test/%.Mod,%,$(wildcard test/*Test.Mod))
TESTBINS := $(TESTS:%=$(BUILD)/%)

.PHONY: all tests test clean install uninstall
.NOTPARALLEL:

all: tests

tests: $(TESTBINS)

$(BUILD):
	mkdir -p $@

$(LIBDIR)/$(LIBRARY)-%.stamp: $(LIBSRC) $(POCBIN) | $(BUILD)
	mkdir -p $(LIBDIR)
	cd src && $(POC) $(call variant-flags,$*) -output-dir $(abspath $(LIBDIR)) \
	  -library $(LIBRARY) $(LIBMODS:%=%.Mod)
	touch $@

$(TESTBINS): $(BUILD)/%: test/%.Mod $(LIBDIR)/$(LIBRARY)-OC.stamp | $(BUILD)
	$(POC) $(POCFLAGS) $(LIBPATH) -import-path test -output-dir $(BUILD) -o $@ $<

# Run every test; report all, fail at the end if any failed.
test: tests
	@rm -rf $(BUILD)/test; mkdir -p $(BUILD)/test; \
	status=0; for t in $(TESTS); do \
	  echo "== $$t"; \
	  (cd $(BUILD)/test && ../$$t < /dev/null > $$t.out 2> $$t.err); got=$$?; \
	  if [ $$got -ne 0 ]; then echo "FAIL - $$t exited with $$got"; status=1; fi; \
	  if [ -s $(BUILD)/test/$$t.err ]; then echo "FAIL - $$t wrote to standard error:"; \
	    cat $(BUILD)/test/$$t.err; status=1; fi; \
	  if grep '^FAIL' $(BUILD)/test/$$t.out; then status=1; fi; \
	  if cmp -s test/$$t.expected $(BUILD)/test/$$t.out; then echo "ok   - $$t: as expected"; \
	  else echo "FAIL - $$t: not as expected"; diff test/$$t.expected $(BUILD)/test/$$t.out | head -20; status=1; fi; \
	done; exit $$status

# install copies the library, in each variant, into $(POCLIBDIR) with poc
# -install-library, which copies only what a program needs. A program then
# finds it with -library-path $(POCLIBDIR). A library records the poc that
# built it, and another poc refuses it: install again after upgrading poc.
define newline


endef

install: $(foreach v,$(VARIANTS),$(LIBDIR)/$(LIBRARY)-$(v).stamp)
	$(foreach v,$(VARIANTS),$(POC) $(call variant-flags,$(v)) \
	  $(LIBPATH) -install-library $(LIBRARY) -output-dir $(POCLIBDIR)$(newline))

# uninstall removes from $(POCLIBDIR)/<triple>/<variant> what install put
# there. It leaves other libraries' files alone, and removes a directory only
# when nothing is left in it. The triple is poc's target.
INSTALLED_FILES := $(LIBRARY).library lib$(LIBRARY).a lib$(LIBRARY).so lib$(LIBRARY).so.0.0 \
  $(foreach m,$(LIBMODS),$(m).sym $(m).owner)

uninstall:
	@triple=$$($(POC) -version | sed -n 's/^target \([^ ]*\).*/\1/p'); \
	if [ -z "$$triple" ]; then echo "uninstall: cannot get the target from $(POC) -version" >&2; exit 1; fi; \
	for v in $(VARIANTS); do \
	  dir=$(POCLIBDIR)/$$triple/$$v; \
	  if [ -d "$$dir" ]; then \
	    echo "cd $$dir && rm -f $(INSTALLED_FILES)"; \
	    (cd "$$dir" && rm -f $(INSTALLED_FILES)) || exit 1; \
	    rmdir "$$dir" 2>/dev/null || :; \
	  fi; \
	done; \
	rmdir $(POCLIBDIR)/$$triple 2>/dev/null || :; \
	rmdir $(POCLIBDIR) 2>/dev/null || :

clean:
	rm -rf $(BUILD)

# Releases (AGENTS.md, "Making a release"). NEWS.md has a section for each
# VERSION.
VERSION := 0.1.0
DIST_BASE := pofonts
DIST_BUILD := build
DIST_TEST = $(MAKE) --no-print-directory test
DIST_INSTALL := yes
include dist.mk
