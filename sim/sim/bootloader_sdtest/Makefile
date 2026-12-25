# Runs the SVUnit tests in this directory with Questa/ModelSim (see bin/run_svunit.py).
PYTHON ?= python

.PHONY: all
all:
	$(PYTHON) ../../../bin/run_svunit.py $(RUN_SVUNIT_ARGS) .

.PHONY: clean
clean:
	rm -rf ../../../target/regressions/sim/bootloader_sdtest
