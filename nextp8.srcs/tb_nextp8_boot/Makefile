# Makefile for tb_nextp8_boot - Full nextp8_top boot testbench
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
	$(SRC_DIR)/nextp8_top.v \
	$(SRC_DIR)/kbd_queue.v \
	$(SRC_DIR)/kbd_event.sv \
	$(SRC_DIR)/dma_arbiter.v \
	$(SRC_DIR)/hdmi/encoder.v \
	$(SRC_DIR)/hdmi/hdmidataencoder.v \
	$(SRC_DIR)/hdmi/hdmi.v \
	$(SRC_DIR)/mkeyboard.v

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

.PHONY: all sim run clean wave help rom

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

# Clean generated files
clean:
	@echo "=== Cleaning generated files ==="
	rm -rf $(WORK_DIR)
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
	@echo "Makefile for exec_tb - Full nextp8_top Execution Testbench"
	@echo ""
	@echo "Targets:"
	@echo "  make		  - Compile and run simulation"
	@echo "  make sim	  - Same as 'make'"
	@echo "  make run	  - Run simulation (skip recompile)"
	@echo "  make wave	 - Open waveform viewer"
	@echo "  make clean	- Remove all generated files"
	@echo "  make help	 - Show this help message"
	@echo ""
	@echo "Options:"
	@echo "  TIMEOUT=<sec>	  - Simulation timeout in seconds (default: 60)"
	@echo "  MEM_FILE=<file>	 - Memory file to load into SRAM (default: hello_test_rom.mem)"
	@echo "  POST_TARGET=<val>\t - POST code target value (default: 12)"
	@echo ""
	@echo "Examples:"
	@echo "  make\t\t\t\t  # Run with defaults"
	@echo "  make sim TIMEOUT=120\t\t  # Run with 120 second timeout"
	@echo "  make sim MEM_FILE=dhrystone-rom.mem  # Run with Dhrystone ROM"
	@echo "  make sim POST_TARGET=7\t\t  # Run with different POST target"
	@echo ""
	@echo "This testbench instantiates the full nextp8_top module"
	@echo "with simulated external interfaces (SRAM, UART etc.)"
	@echo "Exits successfully when POST code reaches POST_TARGET."
