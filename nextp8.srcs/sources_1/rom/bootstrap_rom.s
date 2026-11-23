/*
 * Bootstrap ROM assembly code for nextp8-core
 * This code is loaded into the embedded 1KiB block RAM at address 0xf00000
 * and runs on CPU reset before jumping to the SRAM loader.
 */

/* Include nextp8.h for MMIO register addresses */
#include "asm/nextp8.h"

    .section .vectors,"a"
    .global _vectors
_vectors:
    .long   0x00000000      /* Vector 0: Initial SP = 0 (no stack yet) */
    .long   _start          /* Vector 1: Initial PC = bootstrap entry point */
    .long   0               /* Vector 2: Reserved */
    .long   0               /* Vector 3: NMI */
    .long   0               /* Vector 4: Bus error */
    .long   0               /* Vector 5: Address error */
    .long   0               /* Vector 6: Illegal instruction */
    .long   0               /* Vector 7: Zero divide */
    .long   0               /* Vector 8: CHECK */
    .long   0               /* Vector 9: PRIVILEGE violation */
    .long   0               /* Vector 10: Trace */
    .long   0               /* Vector 11: Line-A emulator */
    .long   0               /* Vector 12: Line-F emulator */
    .long   0               /* Vector 13: Reserved */
    .long   0               /* Vector 14: Reserved */
    .long   0               /* Vector 15: Reserved */
    .long   0               /* Vector 16: Reserved */
    .long   0               /* Vector 17: Reserved */
    .long   0               /* Vector 18: Reserved */
    .long   0               /* Vector 19: Reserved */
    .long   0               /* Vector 20: Reserved */
    .long   0               /* Vector 21: Reserved */
    .long   0               /* Vector 22: Reserved */
    .long   0               /* Vector 23: Reserved */
    .long   0               /* Vector 24: Reserved */
    .long   0               /* Vector 25: Reserved */
    .long   0               /* Vector 26: Reserved */
    .long   0               /* Vector 27: Reserved */
    .long   0               /* Vector 28: Reserved */
    .long   0               /* Vector 29: Reserved */
    .long   0               /* Vector 30: Spurious interrupt */
    .long   0               /* Vector 31: Auto vector 0 */
    .long   0               /* Vector 32: Auto vector 1 */
    .long   0               /* Vector 33: Auto Vector 2 */
    .long   0               /* Vector 34: Auto Vector 3 */
    .long   0               /* Vector 35: Auto Vector 4 */
    .long   0               /* Vector 36: Auto Vector 5 */
    .long   0               /* Vector 37: Auto Vector 6 */
    .long   0               /* Vector 38: Auto Vector 7 */
    .long   0               /* Vector 39: Spurious interrupt */
    .long   0               /* Vector 40: Level 1 interrupt */
    .long   0               /* Vector 41: Level 2 interrupt */
    .long   0               /* Vector 42: Level 3 interrupt */
    .long   0               /* Vector 43: Level 4 interrupt */
    .long   0               /* Vector 44: Level 5 interrupt */
    .long   0               /* Vector 45: Level 6 interrupt */
    .long   0               /* Vector 46: Level 7 interrupt */
    .long   0               /* Vector 47: Spurious interrupt */
    .long   0               /* Vector 48: IRQ 0 */
    .long   0               /* Vector 49: IRQ 1 */
    .long   0               /* Vector 50: IRQ 2 */
    .long   0               /* Vector 51: IRQ 3 */
    .long   0               /* Vector 52: IRQ 4 */
    .long   0               /* Vector 53: IRQ 5 */
    .long   0               /* Vector 54: IRQ 6 */
    .long   0               /* Vector 55: IRQ 7 */
    .long   0               /* Vector 56: IRQ 8 */
    .long   0               /* Vector 57: IRQ 9 */
    .long   0               /* Vector 58: IRQ 10 */
    .long   0               /* Vector 59: IRQ 11 */
    .long   0               /* Vector 60: IRQ 12 */
    .long   0               /* Vector 61: IRQ 13 */
    .long   0               /* Vector 62: IRQ 14 */
    .long   0               /* Vector 63: IRQ 15 */

    .section .text
    .global _start
_start:
    /* POST 4: Bootstrap ROM started */
    lea     _POST_CODE, %a0
    move.b  #4, (%a0)

    /* Disable ROM overlay via MMIO register at _ROM_OVERLAY_CONTROL */
    /* This makes 0x00000000 map to SRAM, but 0xf0000000 still responds */
    lea     _ROM_OVERLAY_CONTROL, %a0
    move.b  #1, (%a0)

    /* SRAM validation test */
    /* Test writes to various addresses and alignments */

    /* Test 1: Write zeros to 4 consecutive words at 0x7FFF0 */
    lea     0x7FFF0, %a0
    move.l  #0, (%a0)
    move.l  #0, 4(%a0)
    move.l  #0, 8(%a0)
    move.l  #0, 12(%a0)

    /* Test 2: Write byte to odd address 0x7FFF7 */
    lea     0x7FFF7, %a0
    move.b  #0xAA, (%a0)

    /* Test 3: Write byte to even address 0x7FFF8 */
    lea     0x7FFF8, %a0
    move.b  #0xBB, (%a0)

    /* Test 4: Write 16-bit word to address 0x7FFFA */
    lea     0x7FFFA, %a0
    move.w  #0xCCCC, (%a0)

    /* Test 5: Write 32-bit doubleword to address 0x7FFFC */
    lea     0x7FFFC, %a0
    move.l  #0xDDDDCCCC, (%a0)

    /* Now read them back and verify */

    /* Read back from 0x7FFF0 (should be 0) */
    lea     0x7FFF0, %a0
    move.l  (%a0), %d0
    cmp.l   #0, %d0
    bne     validation_fail

    /* Read back byte from 0x7FFF7 (should be 0xAA) */
    lea     0x7FFF7, %a0
    move.b  (%a0), %d0
    cmp.b   #0xAA, %d0
    bne     validation_fail

    /* Read back byte from 0x7FFF8 (should be 0xBB) */
    lea     0x7FFF8, %a0
    move.b  (%a0), %d0
    cmp.b   #0xBB, %d0
    bne     validation_fail

    /* Read back word from 0x7FFFA (should be 0xCCCC) */
    lea     0x7FFFA, %a0
    move.w  (%a0), %d0
    cmp.w   #0xCCCC, %d0
    bne     validation_fail

    /* Read back long from 0x7FFFC (should be 0xDDDDCCCC) */
    lea     0x7FFFC, %a0
    move.l  (%a0), %d0
    cmp.l   #0xDDDDCCCC, %d0
    bne     validation_fail

    /* POST 5: Validation passed */
    lea     0x800003, %a0    /* _POST_CODE address */
    move.b  #5, (%a0)

#ifdef SRAM_DUMP
    /* Dump the SRAM regions listed in dump_regions to the UART as hex, in
     * the format of `od -Ax -tx1`: a 6-digit offset, then 16 bytes per line
     * in address order, each line ending in \r\n. There is no stack (SP is 0 and
     * the stack would overwrite the SRAM being dumped), so the helpers
     * below are "called" with a return address in a register: putc via %a6,
     * puthex via %a5.
     * Uses %d0, %d1, %d4-%d6, %a2-%a6. */
    lea     dump_regions, %a4

dump_region:
    movea.l (%a4)+, %a2         /* region start */
    move.l  (%a4)+, %d0         /* region end (exclusive); 0 = end of table */
    beq     dump_done
    movea.l %d0, %a3

dump_line:
    cmpa.l  %a3, %a2
    bhs     dump_region

    /* 6-digit offset */
    move.l  %a2, %d4
    moveq   #5, %d5
    lea     1f, %a5
    bra     puthex
1:
    moveq   #15, %d6            /* 16 bytes per line */
dump_byte:
    moveq   #32, %d0            /* ' ' */
    lea     1f, %a6
    bra     putc
1:
    move.b  (%a2)+, %d4
    moveq   #1, %d5
    lea     1f, %a5
    bra     puthex
1:
    dbra    %d6, dump_byte

    moveq   #13, %d0            /* '\r' */
    lea     1f, %a6
    bra     putc
1:
    moveq   #10, %d0            /* '\n' */
    lea     dump_line, %a6
    bra     putc

/* puthex: print the low %d5+1 nibbles of %d4 as lowercase hex, most
 * significant first. Clobbers %d0, %d1, %d5. Returns via %a5. */
puthex:
    move.l  %d4, %d0
    move.w  %d5, %d1
    lsl.w   #2, %d1             /* shift = 4 * nibble index */
    lsr.l   %d1, %d0
    andi.b  #0x0F, %d0
    cmpi.b  #10, %d0
    blo     1f
    addi.b  #39, %d0            /* 'a' - '0' - 10 */
1:
    addi.b  #48, %d0            /* '0' */
    lea     2f, %a6
    bra     putc
2:
    dbra    %d5, puthex
    jmp     (%a5)

/* putc: write the byte in %d0 to the UART (blocking). Returns via %a6. */
putc:
1:
    btst    #1, _UART_CTRL      /* wait for ready */
    beq     1b
    move.b  %d0, _UART_DATA
    move.b  #0x01, _UART_CTRL   /* write strobe */
2:
    btst    #3, _UART_CTRL      /* wait for write acknowledge */
    beq     2b
    move.b  #0x00, _UART_CTRL   /* clear strobe */
    jmp     (%a6)

/* Regions to dump: start, end (exclusive, multiple of 16 bytes from start).
 * Terminated by an end of 0. */
dump_regions:
    .long   0x000000, 0x000010  /* vector table: initial SP and PC */
    .long   0x000400, 0x0005C0
    .long   0, 0

dump_done:
#endif /* SRAM_DUMP */

    /* ROM image validation (equivalent to the checks in models/sram.sv).
     * The ROM overlay is already disabled, so 0x00000000 maps to SRAM and
     * these checks see the loaded image, not this bootstrap ROM.
     * Failures report POST codes 50 onwards. */
    move.l  0x0000, %d0      /* Initial SP from vector 0 */
    move.l  0x0004, %d1      /* Initial PC from vector 1 */

    /* POST 50: Initial SP is zero */
    moveq   #50, %d2
    tst.l   %d0
    beq     image_fail

    /* POST 51: Initial PC is zero */
    moveq   #51, %d2
    tst.l   %d1
    beq     image_fail

    /* POST 52: Initial PC >= initial SP (unsigned) */
    moveq   #52, %d2
    cmp.l   %d0, %d1
    bhs     image_fail

    /* POST 53: Code at PC is zero. Like the model, use the word at
     * PC[20:1] (byte address PC & 0x3FFFFE), which also keeps this read
     * word-aligned and within SRAM. */
    moveq   #53, %d2
    move.l  %d1, %d3
    and.l   #0x3FFFFE, %d3
    movea.l %d3, %a0
    tst.w   (%a0)
    beq     image_fail

    /* Read vector table from SRAM at 0x00000000 for SP and PC */
    /* After disable, 0x00000000 now maps to SRAM containing loader.bin */
    movea.l %d0, %sp         /* Initial SP from vector 0 */
    movea.l %d1, %a0         /* Initial PC from vector 1 */
    jmp     (%a0)

image_fail:
    /* POST code in d2 (50+): ROM image validation failed - halt */
    lea     _POST_CODE, %a0
    move.b  %d2, (%a0)
    bra     halt_loop

validation_fail:
    /* POST 49: Validation failed - halt */
    lea     _POST_CODE, %a0
    move.b  #49, (%a0)
halt_loop:
    bra     halt_loop
