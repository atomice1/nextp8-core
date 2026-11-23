# Makefile for building bootstrap ROM
# Requires m68k-elf toolchain in PATH

# Toolchain
TOOLCHAIN = m68k-elf-
CPP = m68k-elf-cpp
AS = $(TOOLCHAIN)as
LD = $(TOOLCHAIN)ld
OBJCOPY = $(TOOLCHAIN)objcopy
OBJDUMP = $(TOOLCHAIN)objdump

# Flags
ASFLAGS = -m68000
LDFLAGS = -T bootstrap_rom.ld
CPPFLAGS = -I$(CURDIR)/../../../include

# Optional SRAM hex dump to the UART before jumping to the image:
# (regions are listed in dump_regions in bootstrap_rom.s):
#   make clean && make SRAM_DUMP=1
ifdef SRAM_DUMP
CPPFLAGS += -DSRAM_DUMP
endif

# Files
SRC = bootstrap_rom.s
PREPROCESSED = bootstrap_rom.i
OBJ = bootstrap_rom.o
ELF = bootstrap_rom.elf
BIN = bootstrap_rom.bin
MEM = bootstrap_rom.mem
LST = bootstrap_rom.lst

.PHONY: all clean

all: $(MEM)

# Preprocess assembly source
$(PREPROCESSED): $(SRC)
	$(CPP) $(CPPFLAGS) $< -o $@

# Assemble
$(OBJ): $(PREPROCESSED)
	$(AS) $(ASFLAGS) -o $@ $<

# Link
$(ELF): $(OBJ) bootstrap_rom.ld
	$(LD) $(LDFLAGS) -o $@ $<

# Create binary (pad to 1KiB with zeros to include vectors section)
# The vectors section is at 0xf00000, text at 0xf00100
$(BIN): $(ELF)
	@echo "Creating binary ROM image (1KiB)..."
	@m68k-elf-objcopy -O binary $< $@
	@echo "ROM created: $@"
	@echo "Size: $$(stat -c%s $<) bytes"

# Create listing
$(LST): $(ELF)
	$(OBJDUMP) -d $< > $@

# Convert to memory hex file
# The .mem file format is word-addressed hex format for $readmemh
$(MEM): $(BIN)
	@echo "Converting binary to .mem format..."
	@od -v -w2 -Ax -tx2 --endian=big $< | cut -d' ' -f2 -s > $@
	@echo "ROM created: $@"
	@echo "Size: $$(stat -c%s $<) bytes"

clean:
	rm -f $(PREPROCESSED) $(OBJ) $(ELF) $(BIN) $(MEM) $(LST)

help:
	@echo "Makefile for bootstrap ROM"
	@echo ""
	@echo "Targets:"
	@echo "  make all (default) - Build ROM memory file"
	@echo "  make clean         - Remove generated files"
	@echo ""
	@echo "Generated files:"
	@echo "  $(MEM)  - Memory file for $readmemh in nextp8_top.v"
	@echo "  $(BIN)  - Raw binary ROM image"
	@echo "  $(LST)  - Disassembly listing"
