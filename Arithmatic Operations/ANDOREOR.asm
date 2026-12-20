.global _start
_start:
    MOV R0, #0xFF
    MOV R1, #22
    AND R2, R0, R1
    ORR R3, R0, R1
    EOR R4, R0, R1