/*
 * joystick_test.s
 * 68K test program for joystick MMIO registers.
 *
 * This program tests:
 * 1. Reading joystick 0 matrix at 0x800049 (byte read)
 * 2. Reading joystick 1 matrix at 0x80004B (byte read)
 * 3. Reading latched joystick 0 at 0x80004D (byte read)
 * 4. Reading latched joystick 1 at 0x80004F (byte read)
 * 5. Clearing latched joystick buttons by writing to 0x80004D-0x80004F
 *
 * Joystick bit mapping (per joystick, 8 bits):
 *   bit 0: up (joyp1_i) - active low (0 = pressed)
 *   bit 1: down (joyp2_i) - active low
 *   bit 2: left (joyp3_i) - active low
 *   bit 3: right (joyp4_i) - active low
 *   bit 4: button 1 (joyp6_i) - active low
 *   bit 5: button 2 (joyp9_i) - active low
 *   bits 6-7: unused
 *
 * MMIO register format:
 *   Byte read on odd address returns the 8-bit joystick value
 *
 * Write to latched registers clears bits (AND NOT operation):
 *   latched_value = latched_value & ~write_data
 */

    .section .text
    .global _start

/* Include nextp8.h for MMIO register addresses */
#include "asm/nextp8.h"

_start:
    /* Initialize stack pointer */
    move.l  #0x00010000, %sp

    /* POST 6: Starting test */
    move.b  #6, _POST_CODE

    move.w  #0, _DEBUG_REG_LO
    move.w  #0, _DEBUG_REG_HI

    /* Wait a bit for testbench to see POST 6 */
    move.l  #1000, %d0
1:  subq.l  #1, %d0
    bne     1b

    /* POST 7: Check initial joystick release state (all bits 0 = all released) */
    move.b  #7, _POST_CODE

    /* Read joystick 0 and check it's 0x00 (all released) */
    move.b  _JOYSTICK0, %d0
    move.b  %d0, _DEBUG_REG_LO  /* Debug: write value to debug register */
    cmp.b   #0x00, %d0
    bne     fail_js0_initial

    /* POST 8: Initial release check passed */
    move.b  #8, _POST_CODE

    /* Wait for testbench to set joystick 0 inputs */
    move.l  #1000, %d0
1:  subq.l  #1, %d0
    bne     1b

    /* POST 9: Reading joystick 0 inputs (should be down = 0x04) */
    move.b  _JOYSTICK0, %d0
    move.b  %d0, _DEBUG_REG_LO  /* Debug: write value to debug register */
    cmp.b   #0x04, %d0
    bne     fail_js0_value

    /* POST 10: Joystick 0 inputs verified */
    move.b  #10, _POST_CODE

    /* Wait for testbench to set joystick 1 inputs */
    move.l  #1000, %d0
1:  subq.l  #1, %d0
    bne     1b

    /* POST 11: Reading joystick 1 inputs (should be left = 0x02) */
    move.b  _JOYSTICK1, %d0
    cmp.b   #0x02, %d0
    bne     fail_js1_value

    /* POST 12: Joystick 1 inputs verified */
    move.b  #12, _POST_CODE

    /* Wait for testbench to prepare for latching test */
    move.l  #1000, %d0
1:  subq.l  #1, %d0
    bne     1b

    /* POST 13: Starting latching test */
    move.b  #13, _POST_CODE

    /* Write to joystick 0 latched to test clear operation */
    move.b  #0x01, %d0
    move.b  %d0, _JOYSTICK0_LATCHED
    move.b  _JOYSTICK0_LATCHED, %d0
    cmp.b   #0xFE, %d0
    bne     fail_js0_latch

    /* POST 14: Joystick 0 latched bit 0 cleared */
    move.b  #14, _POST_CODE

    /* Write to joystick 1 latched register */
    move.b  #0x01, %d0
    move.b  %d0, _JOYSTICK1_LATCHED
    move.b  _JOYSTICK1_LATCHED, %d0
    cmp.b   #0xFE, %d0
    bne     fail_js1_latch

    /* POST 15: Joystick 1 latched bit 0 cleared */
    move.b  #15, _POST_CODE

    /* Clear all latched bits */
    move.b  #0x3F, %d0
    move.b  %d0, _JOYSTICK0_LATCHED
    move.b  %d0, _JOYSTICK1_LATCHED

    /* Wait for latched values to settle */
    move.l  #1000, %d0
1:  subq.l  #1, %d0
    bne     1b

    /* POST 16: Reading and verifying latched values (should be 0x00) */
    move.b  _JOYSTICK0_LATCHED, %d0
    cmp.b   #0x00, %d0
    bne     fail_latch_verify

    move.b  _JOYSTICK1_LATCHED, %d0
    cmp.b   #0x00, %d0
    bne     fail_latch_verify

    /* POST 17: Latched values verified as all low */
    move.b  #17, _POST_CODE

    /* Wait for testbench to see POST 17 */
    move.l  #1000, %d0
1:  subq.l  #1, %d0
    bne     1b

    /* POST 22: Success! */
    move.b  #22, _POST_CODE

done:
    bra     done

/* Failure handlers with specific POST codes */
fail_js0_initial:
    move.b  #51, _POST_CODE
    bra     fail_loop

fail_js1_initial:
    move.b  #52, _POST_CODE
    bra     fail_loop

fail_js0_value:
    move.b  #53, _POST_CODE
    bra     fail_loop

fail_js1_value:
    move.b  #54, _POST_CODE
    bra     fail_loop

fail_js0_latch:
    move.b  #55, _POST_CODE
    bra     fail_loop

fail_js1_latch:
    move.b  #56, _POST_CODE
    bra     fail_loop

fail_latch_verify:
    move.b  #57, _POST_CODE
    bra     fail_loop

fail_loop:
    bra     fail_loop

/* Reset vectors at beginning of ROM */
    .section .vectors, "a"
    .long   0x00010000      /* Initial SP */
    .long   _start          /* Initial PC */
