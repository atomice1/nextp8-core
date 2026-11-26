# Makefile for tb_nextp8_boot_issue5 - Full nextp8_top_issue5 boot testbench
#
# Usage:
#   make		  - Compile and run simulation
#   make clean	- Remove generated files
#   make wave	 - Open waveform viewer (after simulation)

# Paths
SRC_DIR = ../sources_1
IP_GEN_DIR = ../../nextp8.gen/sources_1/ip
TB_DIR = .
ROM_DIR = $(SRC_DIR)/rom

# Verilog source files
VERILOG_SOURCES = \
	$(SRC_DIR)/kbd_queue.v \
	$(SRC_DIR)/kbd_event.sv \
	$(SRC_DIR)/dma_arbiter.v \
	$(SRC_DIR)/hdmi/encoder.v \
	$(SRC_DIR)/hdmi/hdmidataencoder.v \
	$(SRC_DIR)/hdmi/hdmi.v \
	$(SRC_DIR)/mkeyboard.v \
	$(SRC_DIR)/nextp8_top.v

# IP core simulation files (generated)
IP_SOURCES = \
	$(IP_GEN_DIR)/pll_1/pll_sim_netlist.v \
	$(IP_GEN_DIR)/pll_hdmi_1/pll_hdmi_sim_netlist.v \
	$(IP_GEN_DIR)/vram_main_1/vram_main_sim_netlist.v \
	$(IP_GEN_DIR)/vram_overlay_1/vram_overlay_sim_netlist.v

# SystemVerilog source files
SYSTEMVERILOG_SOURCES = \
	$(SRC_DIR)/hdmi/hdmidelay.sv \
	$(SRC_DIR)/p8audio.sv \
	$(SRC_DIR)/fp_ops.sv \
	$(SRC_DIR)/p8sfx_core_mux.sv \
	$(SRC_DIR)/ps2_interface.sv \
	$(SRC_DIR)/keyboard.sv \
	$(SRC_DIR)/mouse.sv \
	../models/sram.sv \
	exec_tb.sv

# VHDL source files
VHDL_SOURCES = \
	$(SRC_DIR)/nextp8_top_issue5.vhd \
	$(SRC_DIR)/p8video.vhd \
	$(SRC_DIR)/dac.vhd \
	$(SRC_DIR)/flashboot_256.vhd \
	$(SRC_DIR)/hdmi_out_xilinx.vhd \
	$(SRC_DIR)/i2c.vhd \
	$(SRC_DIR)/spi.vhd \
	$(SRC_DIR)/uart.vhd \
	$(SRC_DIR)/md6_joystick_connector_x2.vhd \
	$(SRC_DIR)/TG68K.C-master/TG68K_Pack.vhd \
	$(SRC_DIR)/TG68K.C-master/TG68K_ALU.vhd \
	$(SRC_DIR)/TG68K.C-master/TG68KdotC_Kernel.vhd

# Simulation parameters
TOP = exec_tb
SNAPSHOT = exec_tb_snap
TIMEOUT ?= 60
MEM_FILE ?= hello_test_rom.mem
POST_TARGET ?= 12

# xsim commands
XVLOG = xvlog
XVHDL = xvhdl
XELAB = xelab
XSIM = xsim

# Build directory
WORK_DIR = xsim.dir

# Post-implementation timing simulation
# The netlist and SDF are written from the routed checkpoint by scripts/write_timesim.tcl
# (regenerated whenever the checkpoint is newer). The netlist is compiled into its own
# library so its modules (e.g. UART, nextp8) cannot clash with RTL or testbench units.
VIVADO ?= vivado
XILINX_VIVADO ?= $(abspath $(dir $(shell which $(XVLOG)))..)
SCRIPT_DIR = ../../scripts
XPR ?= ../../nextp8-issue5.xpr
IMPL_RUN ?= impl_1
IMPL_JOBS ?= $(shell nproc)
IMPL_DCP ?= ../../nextp8-issue5.runs/$(IMPL_RUN)/nextp8_top_issue5_routed.dcp
# SKIP_IMPL=1 uses the existing routed checkpoint without checking it is up to date
SKIP_IMPL ?= 0
CORNER ?= slow
TS_DIR = timesim
TS_NETLIST = $(TS_DIR)/nextp8_top_issue5_time_$(CORNER).v
TS_SDF = $(TS_DIR)/nextp8_top_issue5_time_$(CORNER).sdf
TS_NET_LIB = timesim_net
TS_TB_LIB = timesim_tb
TS_SNAPSHOT = exec_tb_time_$(CORNER)
TS_TIMEOUT ?= 14400
# slow corner: maximum delays (setup); fast corner: minimum delays (hold)
TS_DELAY = $(if $(filter fast,$(CORNER)),--mindelay,--maxdelay)
GLBL = $(XILINX_VIVADO)/data/verilog/src/glbl.v

.PHONY: all sim run clean wave help rom timing-impl timing-netlist timing-compile timing-elaborate timing-sim timing-run timing-wave FORCE

all: rom sim

# Build ROM
rom:
	@echo "=== Building hello test ROM ==="
	@$(MAKE) -f Makefile.rom
	@echo ""

# Compile VHDL sources
compile_vhdl:
	@echo "=== Compiling VHDL sources ==="
	$(XVHDL) $(VHDL_SOURCES)
	@echo ""

# Compile Verilog sources
compile_verilog: compile_vhdl bootstrap_rom.mem
	@echo "=== Compiling Verilog/SystemVerilog sources ==="
	$(XVLOG) $(IP_SOURCES) $(VERILOG_SOURCES)
	$(XVLOG) --sv $(SYSTEMVERILOG_SOURCES)
	@echo ""

# Elaborate design
elaborate: compile_verilog
	@echo "=== Elaborating design ==="
	$(XELAB) $(TOP) -s $(SNAPSHOT) -debug typical \
		--timescale 1ns/1ps \
		--generic_top MEM_FILE=$(MEM_FILE) \
		--generic_top POST_TARGET=$(POST_TARGET) \
		-L unisims_ver -L unimacro_ver -L secureip \
		-L blk_mem_gen_v8_4_11 -L xpm \
		glbl
	@echo ""

# Run simulation
sim: elaborate
	@echo "=== Running simulation (timeout: $(TIMEOUT)s) ==="
	@timeout $(TIMEOUT) $(XSIM) $(SNAPSHOT) -runall || \
		(if [ $$? -eq 124 ]; then \
			echo "ERROR: Simulation timed out after $(TIMEOUT) seconds"; \
			exit 1; \
		else \
			exit $$?; \
		fi)
	@echo ""
	@echo "=== Simulation complete ==="

# Alternative: just run (if already compiled)
run:
	@echo "=== Running simulation (assuming already compiled) ==="
	@timeout $(TIMEOUT) $(XSIM) $(SNAPSHOT) -runall || \
		(if [ $$? -eq 124 ]; then \
			echo "ERROR: Simulation timed out after $(TIMEOUT) seconds"; \
			exit 1; \
		else \
			exit $$?; \
		fi)

# Open waveform viewer
wave:
	@if [ -f $(SNAPSHOT).wdb ]; then \
		echo "=== Opening waveform viewer ==="; \
		$(XSIM) --gui $(SNAPSHOT).wdb & \
	else \
		echo "ERROR: No waveform database found. Run simulation first."; \
	fi

# ---------------------------------------------------------------------------
# Post-implementation timing simulation
# ---------------------------------------------------------------------------

# Re-run synthesis/implementation (through route_design) if Vivado reports the project's
# runs out of date. The checkpoint's timestamp only changes when the run is redone, so the
# netlist below is only rewritten when needed.
ifneq ($(SKIP_IMPL),1)
$(IMPL_DCP): FORCE
	@echo "=== Checking $(IMPL_RUN) in $(XPR) is up to date ==="
	$(VIVADO) -mode batch -nojournal -nolog -source $(SCRIPT_DIR)/update_impl.tcl \
		-tclargs $(XPR) $(IMPL_RUN) $(IMPL_JOBS)
	@echo ""
endif

FORCE:

timing-impl: $(IMPL_DCP)

# Write the timing netlist + SDF from the routed checkpoint
$(TS_NETLIST): $(IMPL_DCP) $(SCRIPT_DIR)/write_timesim.tcl
	@echo "=== Writing timing netlist and SDF ($(CORNER) corner) from $(IMPL_DCP) ==="
	$(VIVADO) -mode batch -nojournal -nolog -source $(SCRIPT_DIR)/write_timesim.tcl \
		-tclargs $(IMPL_DCP) $(TS_NETLIST) $(TS_SDF) $(CORNER)
	@echo ""

timing-netlist: $(TS_NETLIST)

timing-compile: $(TS_NETLIST) bootstrap_rom.mem
	@echo "=== Compiling timing netlist and testbench ==="
	$(XVLOG) --relax -work $(TS_NET_LIB) $(TS_NETLIST)
	$(XVLOG) -work $(TS_TB_LIB) $(GLBL)
	$(XVLOG) --sv -work $(TS_TB_LIB) ../models/sram.sv exec_tb.sv
	$(XVHDL) -work $(TS_TB_LIB) tb_uart.vhd
	@echo ""

# Default (inertial) pulse handling: a pulse shorter than a cell's or net's delay does
# not get through, as in hardware. With pulse rejection disabled (-pulse_r 0 etc. and
# -transport_int_delays), a burst of glitches can leave a cell's output at a stale
# value: an output change scheduled through one path's delay lands after the change
# from a later input event, so it wins (seen on CARRY4s in the TG68K address adder,
# which then held a value their inputs could not produce).
timing-elaborate: timing-compile
	@echo "=== Elaborating timing simulation ($(CORNER) corner, $(TS_DELAY)) ==="
	$(XELAB) $(TS_TB_LIB).$(TOP) $(TS_TB_LIB).glbl -s $(TS_SNAPSHOT) -debug typical \
		--relax --mt auto $(TS_DELAY) \
		--timescale 1ns/1ps \
		--generic_top MEM_FILE=$(MEM_FILE) \
		--generic_top POST_TARGET=$(POST_TARGET) \
		-L $(TS_NET_LIB) -L simprims_ver -L secureip
	@echo ""

timing-sim: timing-elaborate
	@echo "=== Running timing simulation (timeout: $(TS_TIMEOUT)s) ==="
	@timeout $(TS_TIMEOUT) $(XSIM) $(TS_SNAPSHOT) -runall || \
		(if [ $$? -eq 124 ]; then \
			echo "ERROR: Timing simulation timed out after $(TS_TIMEOUT) seconds"; \
			exit 1; \
		else \
			exit $$?; \
		fi)
	@echo ""
	@echo "=== Timing simulation complete ==="

# Run the timing simulation again without rebuilding
timing-run:
	@timeout $(TS_TIMEOUT) $(XSIM) $(TS_SNAPSHOT) -runall

timing-wave:
	@if [ -f $(TS_SNAPSHOT).wdb ]; then \
		$(XSIM) --gui $(TS_SNAPSHOT).wdb & \
	else \
		echo "ERROR: No timing waveform database found. Run 'make timing-sim' first."; \
	fi

# Clean generated files
clean:
	@echo "=== Cleaning generated files ==="
	rm -rf $(WORK_DIR)
	rm -rf $(TS_DIR)
	rm -rf .Xil
	rm -f *.jou *.log *.pb
	rm -f *.wdb
	rm -f xsim.ini
	@$(MAKE) -f Makefile.rom clean
	@rm -f hello_test_rom.mem
	@echo "Clean complete"

bootstrap_rom.mem: $(ROM_DIR)/bootstrap_rom.mem
	@echo "Copying bootstrap_rom.mem..."
	@cp -u $< $@

# Help target
help:
	@echo "Makefile for exec_tb - Full nextp8_top_issue5 Execution Testbench"
	@echo ""
	@echo "Targets:"
	@echo "  make		  - Compile and run simulation"
	@echo "  make sim	  - Same as 'make'"
	@echo "  make run	  - Run simulation (skip recompile)"
	@echo "  make wave	 - Open waveform viewer"
	@echo "  make clean	- Remove all generated files"
	@echo "  make timing-sim  - Post-implementation timing simulation. Re-runs synthesis and"
	@echo "                     implementation first if Vivado reports them out of date, then"
	@echo "                     writes the netlist + SDF if the routed checkpoint changed"
	@echo "  make timing-impl - Only bring the implementation up to date"
	@echo "  make timing-run  - Re-run the timing simulation (skip rebuild)"
	@echo "  make timing-wave - Open the timing simulation waveform"
	@echo "  make help	 - Show this help message"
	@echo ""
	@echo "Options:"
	@echo "  TIMEOUT=<sec>	  - Simulation timeout in seconds (default: 60)"
	@echo "  MEM_FILE=<file>	 - Memory file to load into SRAM (default: hello_test_rom.mem)"
	@echo "  CORNER=slow|fast - Timing corner for timing-sim (default: slow; fast uses min delays)"
	@echo "  IMPL_DCP=<file>  - Routed checkpoint (default: $(IMPL_DCP))"
	@echo "  SKIP_IMPL=1      - Use the existing routed checkpoint without checking it"
	@echo "  IMPL_JOBS=<n>    - Parallel jobs for synthesis/implementation (default: nproc)"
	@echo "  TS_TIMEOUT=<sec> - Timing simulation timeout in seconds (default: 14400)"
	@echo ""
	@echo "Examples:"
	@echo "  make\t\t\t\t  # Run with defaults"
	@echo "  make sim TIMEOUT=120\t\t  # Run with 120 second timeout"
	@echo "  make sim MEM_FILE=dhrystone-rom.mem  # Run with Dhrystone ROM"
	@echo ""
	@echo "This testbench instantiates the full nextp8_top_issue5 module"
	@echo "with simulated external interfaces (SRAM, UART etc.)"
	@echo "Exits successfully when UART receives expected message."