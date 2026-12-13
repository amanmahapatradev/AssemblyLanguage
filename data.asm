.global _start

.text
_start:
    LDR R0, =list
    LDR R1, [R0]        @ list[0] = 4
    LDR R2, [R0, #4]    @ list[1] = 5

    MOV R7, #1          @ sys_exit
    SWI 0

.data
list:
    .word 4, 5, -9, 1, 0, 2, -3

@ list = [4,5,-9,1,0,2,-3]
@ list[1] in ARM is [R0, #4] (4 bytes per .word)
