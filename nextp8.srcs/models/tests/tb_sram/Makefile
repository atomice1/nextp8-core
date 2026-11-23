# Makefile for the SRAM model (models/sram.sv) testbench using Vivado xsim
#
# Usage:
#   make          - Compile and run simulation
#   make wave     - Open waveform viewer
#   make clean    - Remove generated files

SRC_DIR = ../..
TOP = tb_sram
SNAPSHOT = $(TOP)_snap
TIMEOUT = 120

SYSTEMVERILOG_SOURCES = $(SRC_DIR)/sram.sv $(TOP).sv

.PHONY: all sim compile elaborate wave clean
all: sim

compile:
	xvlog --sv $(SYSTEMVERILOG_SOURCES)

elaborate: compile
	xelab $(TOP) -s $(SNAPSHOT) -debug typical

sim: elaborate
	timeout $(TIMEOUT) xsim $(SNAPSHOT) -runall | tee sim.log
	@grep -q "TESTS PASSED" sim.log

wave: elaborate
	xsim $(SNAPSHOT) -gui

clean:
	rm -rf xsim.dir .Xil *.jou *.log *.pb *.wdb
