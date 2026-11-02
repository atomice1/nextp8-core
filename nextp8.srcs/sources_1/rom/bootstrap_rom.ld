/*
 * bootstrap_rom.ld
 * Linker script for bootstrap ROM
 * ROM is 1KiB at address 0xf00000
 */

MEMORY
{
    ROM (rx) : ORIGIN = 0xf00000, LENGTH = 1K
}

SECTIONS
{
    /* Reset vectors at 0xf00000 - must be ALLOC, LOAD for objcopy binary */
    .vectors 0xf00000 :
    {
        KEEP(*(.vectors))
    } > ROM

    /* Bootstrap code at 0xf00100 */
    .text 0xf00100 :
    {
        *(.text)
        *(.text.*)
        *(.rodata)
        *(.rodata.*)
    } > ROM
}
