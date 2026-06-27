ENTRY(_start)
SECTIONS {
    . = 0x80000000;
    .text   : {
        KEEP(*(.text.boot))
        *(.text*)
    }
    .rodata : { *(.rodata*) }
    .data   : { *(.data*) }
    .bss    : { *(.bss*) }

    . = ALIGN(16);
    . += 0x4000;           /* 16 KiB stack (2D needs no deep call chains) */
    __stack_top = .;
}
