ENTRY(_start)

MEMORY {
    ddr (rwx) : ORIGIN = 0x10000000, LENGTH = 26M
}

PHDRS {
    text PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}

SECTIONS {
    .text : {
        KEEP(*(.text.init))
        *(.text .text.*)
    } > ddr :text
    .rodata : {
        *(.rodata .rodata.* .srodata .srodata.*)
    } > ddr :text
    .data : {
        *(.data .data.* .got .got.*)
        PROVIDE(__global_pointer$ = . + 0x800);
        *(.sdata .sdata.*)
    } > ddr :data
    .bss (NOLOAD) : {
        . = ALIGN(16);
        __bss_start = .;
        *(.sbss .sbss.* .bss .bss.*)
        *(COMMON)
        . = ALIGN(16);
        __bss_end = .;
    } > ddr :data
    __heap_start = __bss_end;
    __stack_top = ORIGIN(ddr) + LENGTH(ddr);
    __heap_end = __stack_top - 1M;
    __wad_base = __stack_top;
    ASSERT(__heap_start + 16M <= __heap_end, "Doom requires at least 16 MiB of heap")
}
