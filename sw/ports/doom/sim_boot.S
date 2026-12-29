    .section .text.init
    .globl _start
_start:
    li t0, 0xC3040000
    li t1, 0x80
    sw t1, 12(t0)
    li t1, 6
    sw t1, 0(t0)
    sw zero, 4(t0)
    li t1, 3
    sw t1, 12(t0)
    li t1, 1
    sw t1, 8(t0)
    li a0, 4
    la a1, argv
    li t0, 0x10000000
    jr t0

    .balign 4
argv:
    # IWAD size string follows the reserved WAD region.
    .word 0, 0x13a00000, quick_demo, singletics, 0
quick_demo:
    .asciz "--quick-demo"
singletics:
    .asciz "--singletics"
