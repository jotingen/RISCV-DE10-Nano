    .section .text.init
    .globl _start
_start:
    la sp, __mem
    la t0, __stack
    add sp, sp, t0
    andi sp, sp, -16
    call main
1:  j 1b
