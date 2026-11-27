# Check that a module (or a whole Croc-based chip) talks to Croc's OBI crossbar correctly.
#
#   make doctor                                       is this machine ready? (run this first)
#   make check TOP=my_accel RTL=~/my_accel/rtl       one module, in the reference Croc
#   make check TOP="dma regs" RTL="~/dma ~/regs"     several modules at once
#   make check                                        the whole chip repo this folder sits in
#   make check DESIGN=~/ece574f25a                    a whole chip somewhere else
#
# Single steps (same variables):
#   make setup          generate builds/<name>/ (file list, user domain, summary.txt)
#   make obi            one obi-bench test           (TEST=user_obi_user_test by default)
#   make soc            the full-SoC bench
#   make selftest       force faults onto a port and check every one is caught
#   make examples       run the example modules: 3 must pass, 6 broken must fail
#   make summary        print builds/<name>/summary.txt
#   make clean          delete builds/<name>/
#   make help           this text
#   make kit            (maintainers) build obi_check.tar.gz to hand out
#   make install TO=<repo>   (maintainers) copy the kit into <repo>/obi_check
#
# Variables:
#   TOP      top module(s) of the design to check (plug-in mode); NAME=0x2000 sets a size
#   RTL      folder(s), file(s) or .f file list(s) with that RTL
#   BASE     Croc to put the module(s) into (default: the reference Croc in ref_croc/;
#            BASE=repo: the chip repo this folder sits in)
#   DESIGN   a whole Croc-based chip instead of TOP/RTL
#   NAME     name of the setup under builds/ (default: from TOP or DESIGN)
#   SIM      xcelium (default) or verilator
#   SEED     random seed (default 1)
#   TEST     test for `make obi` (default user_obi_user_test)
#   SKIP     user ports to send no traffic to, e.g. SKIP=UserRom (replaces the default
#            skips setup.py chose, listed in summary.txt)
#   X_OK     user ports whose X/Z read data is only a warning, e.g. X_OK=UserRom (a module
#            with nothing behind part of its address range)
#   PLUSARGS extra plusargs for every run, e.g. PLUSARGS="+OBI_TIMEOUT=20000"
# Run on the machine you simulate on: builds/ holds absolute paths.

SHELL := /bin/bash
HERE  := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

TOP    ?=
RTL    ?=
BASE   ?=
DESIGN ?=
SEED   ?= 1
TEST   ?= user_obi_user_test
SKIP   ?=
X_OK   ?=

SIM ?= xcelium

# no TOP and no DESIGN: the Croc design this folder sits in
ifeq ($(strip $(TOP)$(DESIGN)),)
  DESIGN := $(shell cd $(HERE) && python3 ./setup.py --find-design 2>/dev/null)
endif

ifneq ($(strip $(DESIGN)),)
  NAME  ?= $(notdir $(patsubst %/,%,$(DESIGN)))
  SETUP_ARGS := $(abspath $(DESIGN))
else
  NAME  ?= $(subst $(eval) ,_,$(foreach t,$(TOP),$(firstword $(subst =, ,$(t)))))
  SETUP_ARGS := $(if $(filter repo,$(BASE)),repo,$(abspath $(BASE))) $(foreach t,$(TOP),--top $(t)) \
                $(foreach r,$(RTL),--module $(abspath $(r)))
endif

ifneq ($(strip $(SKIP)),)
  export PLUSARGS := +USER_SKIP_PORTS=$(SKIP) $(PLUSARGS)
endif
ifneq ($(strip $(X_OK)),)
  export PLUSARGS := +USER_X_OK_PORTS=$(X_OK) $(PLUSARGS)
endif
export SIM

.PHONY: help check setup obi soc selftest examples summary clean need doctor kit install

help:
	@sed -n '2,/^$$/p' $(HERE)Makefile | sed 's/^# \{0,1\}//'

need:
	@if [ -z "$(strip $(TOP))$(strip $(DESIGN))" ]; then \
	  echo "This folder is not inside a Croc chip repo. Say what to check:"; \
	  echo "  make check TOP=<module> RTL=<folder>   or   make check DESIGN=<chip folder>"; \
	  echo "(make help for everything)"; exit 2; fi
	@if [ -n "$(strip $(TOP))" ] && [ -z "$(strip $(RTL))" ]; then \
	  echo "TOP=$(TOP) needs RTL=<file or folder with its source>"; exit 2; fi

setup: need
	@cd $(HERE) && ./setup.py $(SETUP_ARGS) --name $(NAME) > builds_setup_$(NAME).log 2>&1 \
	  || { cat builds_setup_$(NAME).log; rm -f builds_setup_$(NAME).log; exit 2; }
	@cd $(HERE) && mv -f builds_setup_$(NAME).log builds/$(NAME)/setup.log
	@cd $(HERE) && sed -n '/^User demux/,/^user_domain ports/p;/^Plug-in mode/,$$p' builds/$(NAME)/summary.txt \
	  | grep -v '^user_domain ports\|^Notes:\|^  - '

obi: setup
	@cd $(HERE) && ./run_user.sh $(NAME) obi $(TEST) $(SEED)

soc: setup
	@cd $(HERE) && ./run_user.sh $(NAME) soc user_soc_test $(SEED)

selftest: setup
	@cd $(HERE) && ./selftest.sh $(NAME) obi

# setup, then every check; one summary at the end, exit status 1 if anything failed
check: setup
	@cd $(HERE); fail=0; res=""; \
	first() { L=$$(ls -t builds/$(NAME)/logs/$$1_$$2_$(SEED)_*.log 2>/dev/null | head -1); \
	  [ -n "$$L" ] && grep -m1 -E "UVM_(ERROR|FATAL) /|%Error|\*E," "$$L" | sed -E 's/^.*@ [0-9]+: [^[]*//; s/^%Error: [^ ]*\/([^/]+:)/\1/; s/^[a-z]+: \*E,([A-Z]+) \([^ ]*\/([^/ ]+)\)/*E,\1 \2/' | cut -c1-140; }; \
	for b_t in obi:user_obi_smoke_test obi:user_obi_user_test obi:user_obi_burst_test obi:user_obi_err_test soc:user_soc_test; do \
	  b=$${b_t%%:*}; t=$${b_t#*:}; \
	  if ./run_user.sh $(NAME) $$b $$t $(SEED); then res="$$res\n  PASS  $$b  $$t"; \
	  else res="$$res\n  FAIL  $$b  $$t\n          first error: $$(first $$b $$t)"; fail=1; fi; \
	done; \
	echo; echo "==== $(NAME) ===="; echo -e "$$res" | sed '/^$$/d'; \
	if grep -q "WIRING PROBLEMS" builds/$(NAME)/summary.txt; then \
	  echo "  wiring problems found before simulating:"; grep "^  ! " builds/$(NAME)/summary.txt; fail=1; fi; \
	if [ $$fail = 0 ]; then echo "  -> $(NAME) is connected to the crossbar correctly"; \
	else echo "  -> problems found: logs in builds/$(NAME)/logs/, setup in builds/$(NAME)/summary.txt"; fi; \
	exit $$fail

doctor:
	@cd $(HERE) && SIM=$(SIM) ./doctor.sh

# ---- for maintainers: hand the kit out -------------------------------------------
KIT_FILES := Makefile README.md setup.py plugin.py make_ref.py env.sh run_user.sh doctor.sh selftest.sh \
             check_examples.sh install.sh .gitignore user_obi user_soc examples ref_croc
FAB_DIR   := $(firstword $(wildcard $(HERE)obi_fabric) $(wildcard $(HERE)../common/obi_fabric))

kit:
	@rm -rf $(HERE)builds/.kit && mkdir -p $(HERE)builds/.kit/obi_check
	@cd $(HERE) && cp -r $(KIT_FILES) builds/.kit/obi_check/
	@mkdir -p $(HERE)builds/.kit/obi_check/obi_fabric
	@cp $(FAB_DIR)/*.sv $(FAB_DIR)/*.svh $(HERE)builds/.kit/obi_check/obi_fabric/
	@cd $(HERE)builds/.kit && tar czf $(HERE)obi_check.tar.gz obi_check
	@echo "wrote $(HERE)obi_check.tar.gz (students: tar xzf obi_check.tar.gz in their repo, then cd obi_check; make doctor)"

install: kit
	@if [ -z "$(TO)" ] || [ ! -d "$(TO)" ]; then echo "make install TO=<repo folder>"; exit 2; fi
	@tar xzf $(HERE)obi_check.tar.gz -C $(TO)
	@echo "installed into $(abspath $(TO))/obi_check: cd there and run make doctor"

examples:
	@cd $(HERE) && ./check_examples.sh $(BASE)

summary: need
	@cat $(HERE)builds/$(NAME)/summary.txt

clean: need
	rm -rf $(HERE)builds/$(NAME)
