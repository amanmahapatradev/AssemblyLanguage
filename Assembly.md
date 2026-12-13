# Assembly Language Engineering Notes (Basic to Advanced)

> **Target Architecture:** x86-64 (AMD64) using **Intel / NASM syntax** as the primary notation, with cross-ABI coverage for both **Windows (Microsoft x64)** and **Linux/Unix (System V AMD64)**, plus architecture-agnostic systems principles.

---

## Table of Contents
1. [Foundations & Computer Architecture](#1-foundations--computer-architecture)
2. [Assembly Syntax, Sections & Build Pipeline](#2-assembly-syntax-sections--build-pipeline)
3. [x86-64 Registers & `RFLAGS`](#3-x86-64-registers--rflags)
4. [Memory Layout & Addressing Modes](#4-memory-layout--addressing-modes)
5. [Core Instruction Set](#5-core-instruction-set)
6. [Control Flow & Branching](#6-control-flow--branching)
7. [The Stack, Functions & Calling Conventions (ABI)](#7-the-stack-functions--calling-conventions-abi)
8. [OS Interaction: Syscalls, Windows API & C Interop](#8-os-interaction-syscalls-windows-api--c-interop)
9. [Intermediate Idioms: Strings, Macros & PIC](#9-intermediate-idioms-strings-macros--pic)
10. [Advanced Systems, SIMD & Performance Engineering](#10-advanced-systems-simd--performance-engineering)
11. [Kernel-Level Concepts, Security & Reverse Engineering](#11-kernel-level-concepts-security--reverse-engineering)
12. [Common Pitfalls & Quick Reference](#12-common-pitfalls--quick-reference)

---

## 1. Foundations & Computer Architecture

### 1.1 Where Assembly Sits
Assembly is a **human-readable 1:1 representation of machine code** (with conveniences like labels, macros, and symbolic constants). Unlike C or Rust, it has **no types, no automatic memory management, and no portable standard library**—only raw bytes, registers, addresses, and CPU instructions defined by the **Instruction Set Architecture (ISA)**.

```text
Source (.asm) ──[Assembler: nasm/masm/gas]──▶ Object File (.obj / .o)
                                                    │
Libraries (.lib / .a) ──────────────────────[Linker: link/ld/lld]──▶ Executable (.exe / ELF)
                                                                            │
                                                                    [OS Loader] ──▶ Process in RAM
```

### 1.2 Data Sizes & Terminology
| Term | Size | Bits | x86 / NASM Suffix/Directive |
| :--- | :--- | :--- | :--- |
| Byte | 1 byte | 8 | `BYTE` / `db` |
| Word | 2 bytes | 16 | `WORD` / `dw` |
| Doubleword (DWord) | 4 bytes | 32 | `DWORD` / `dd` |
| Quadword (QWord) | 8 bytes | 64 | `QWORD` / `dq` |
| Double Quadword (OWord/XMM) | 16 bytes | 128 | `OWORD` / `do` |
| YMM Word | 32 bytes | 256 | `YWORD` |
| ZMM Word | 64 bytes | 512 | `ZWORD` |

> **Note:** On x86, a "word" is historically **16 bits** (from the 8086), even on 64-bit CPUs. On ARM/RISC-V, a "word" is typically 32 bits.

### 1.3 Signed Representation (Two's Complement)
Hardware uses **Two's Complement** so addition and subtraction use the exact same adder circuit for signed and unsigned numbers:
- To negate $x$: invert all bits and add 1 ($\sim x + 1$).
- For an $n$-bit integer:
  - **Unsigned range:** $0$ to $2^n - 1$
  - **Signed range:** $-2^{n-1}$ to $2^{n-1} - 1$
- The **MSB (Most Significant Bit)** acts as the sign bit (`1` = negative, `0` = non-negative).
- **Important:** The CPU does not know if a register holds a signed or unsigned value; **you** choose the right instruction or conditional jump (`MUL` vs `IMUL`, `JA` vs `JG`).

### 1.4 Endianness
x86-64 is **Little-Endian**: the **least significant byte (LSB)** is stored at the **lowest memory address**.

Example: storing `0x12345678` at address `0x1000`:
```text
Address:   0x1000   0x1001   0x1002   0x1003
Value:       78       56       34       12
```
Why it matters:
- Reading a 32-bit `DWORD` as an 8-bit `BYTE` from the base address yields the low byte (`0x78`) without offset arithmetic.
- Network protocols (TCP/IP) are **Big-Endian** ("network byte order"), requiring `BSWAP` when parsing packet headers.

### 1.5 Fetch–Decode–Execute (Conceptual vs Modern CPU)
Conceptually, the CPU fetches bytes from `[RIP]`, decodes the opcode, reads operands, executes in the ALU/AGU/FPU, writes back results, and advances `RIP`.
In reality, modern x86-64 CPUs are **pipelined, superscalar, out-of-order, speculative** engines that translate variable-length CISC instructions (1–15 bytes) into fixed-format internal **micro-ops ($\mu\text{ops}$)**.

---

## 2. Assembly Syntax, Sections & Build Pipeline

### 2.1 Intel Syntax vs AT&T Syntax
| Feature | Intel / NASM / MASM | AT&T / GAS (Default on GCC/objdump) |
| :--- | :--- | :--- |
| Operand Order | `dest, src` | `src, dest` |
| Register Prefix | None (`rax`, `rbx`) | `%` (`%rax`, `%rbx`) |
| Immediate Prefix | None (`42`, `0x2A`) | `$` (`$42`, `$0x2A`) |
| Memory Dereference | `[rbx + rcx*4 + 8]` | `8(%rbx, %rcx, 4)` |
| Size Specifier | `mov dword [rax], 1` | `movl $1, (%rax)` |

> Tip: In `objdump` or `gdb`, switch to Intel syntax via `objdump -d -M intel` or `set disassembly-flavor intel`.

### 2.2 Object File Sections
- **`.text`** — Executable machine instructions (Read + Execute, non-writable: `R-X`).
- **`.rodata`** (or `.rdata` on Windows PE) — Read-only constants, string literals, jump tables (`R--`).
- **`.data`** — Initialized mutable global/static variables (`RW-`).
- **`.bss`** — Uninitialized mutable globals/statics. Takes **zero space** in the binary on disk; the OS loader allocates and zero-fills it at load time (`RW-`).

### 2.3 NASM Directives & Data Definitions
```nasm
bits 64                     ; 64-bit mode
default rel                 ; Use RIP-relative addressing by default (essential for PIC/ASLR)

%define BUFFER_SIZE 1024    ; Preprocessor textual substitution
SYS_EXIT equ 60             ; Assembler-time constant (no memory allocated)

section .rodata
    msg     db "Hello, ASM!", 10, 0     ; Null-terminated string with newline
    msg_len equ $ - msg                 ; '$' = current address; computes byte length

section .data
    counter dq 0                        ; 64-bit initialized variable
    arr     dd 10, 20, 30, 40           ; Array of four 32-bit ints

section .bss
    buf     resb BUFFER_SIZE            ; Reserve 1024 uninitialized bytes
    table   resq 16                     ; Reserve 16 quadwords (128 bytes)
```

### 2.4 Typical Build Commands
**Windows (NASM + MSVC/Clang/MinGW linker):**
```powershell
nasm -f win64 program.asm -o program.obj
# Link using gcc (MinGW) or clang against C runtime / Windows APIs:
gcc program.obj -o program.exe
# Or with MSVC linker:
# link program.obj /subsystem:console /entry:main kernel32.lib msvcrt.lib /out:program.exe
```

**Linux (NASM + ld / gcc):**
```bash
nasm -f elf64 program.asm -o program.o
ld program.o -o program          # Standalone (raw syscalls, _start entry)
gcc -no-pie program.o -o program # If using libc (main entry)
```

---

## 3. x86-64 Registers & `RFLAGS`

### 3.1 General-Purpose Registers (16 GPRs)
Each 64-bit GPR can be accessed at narrower widths:

| 64-bit | 32-bit | 16-bit | 8-bit (low) | 8-bit (high) | Traditional Role / Notes |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `RAX` | `EAX` | `AX` | `AL` | `AH` | Accumulator, return value, `MUL`/`DIV` implicit target |
| `RBX` | `EBX` | `BX` | `BL` | `BH` | Base pointer (callee-saved) |
| `RCX` | `ECX` | `CX` | `CL` | `CH` | Counter (`REP`, shifts via `CL`), Win64 arg 1 |
| `RDX` | `EDX` | `DX` | `DL` | `DH` | Data, `MUL`/`DIV` high half, Win64 arg 2 / SysV arg 3 |
| `RSI` | `ESI` | `SI` | `SIL` | — | Source index, SysV arg 2 |
| `RDI` | `EDI` | `DI` | `DIL` | — | Destination index, SysV arg 1 |
| `RBP` | `EBP` | `BP` | `BPL` | — | Frame base pointer (callee-saved) |
| `RSP` | `ESP` | `SP` | `SPL` | — | Stack pointer (always points to top of stack) |
| `R8`–`R15` | `R8D`–`R15D` | `R8W`–`R15W` | `R8B`–`R15B` | — | Extended 64-bit GPRs |

> **CRITICAL x86-64 Rule (32-bit Zero Extension):**
> - Writing to a **32-bit** register (e.g., `mov eax, 5`, `xor eax, eax`) **automatically zeroes the upper 32 bits** of `RAX`. That is why compilers write `xor eax, eax` instead of `xor rax, rax` (saves a `REX` prefix byte).
> - Writing to **16-bit** (`AX`) or **8-bit** (`AL`, `AH`) leaves the upper bits **unchanged** (creating a partial-register dependency stall in some microarchitectures).

### 3.2 Instruction Pointer (`RIP`)
- Holds the virtual address of the **next** instruction to execute.
- Cannot be written directly via `mov rip, ...`; modified indirectly by `JMP`, `CALL`, `RET`, `Jcc`, and interrupts.
- Supports **RIP-relative addressing** (`[rip + offset]` / `[rel sym]`), enabling Position-Independent Code (PIC).

### 3.3 The `RFLAGS` Register
Arithmetic and comparison instructions set status flags in `RFLAGS` (low 32 bits = `EFLAGS`):

| Bit | Flag | Name | Meaning |
| :--- | :--- | :--- | :--- |
| 0 | `CF` | Carry Flag | Unsigned overflow / borrow out of MSB |
| 2 | `PF` | Parity Flag | `1` if the lowest byte of result has an even number of `1` bits |
| 4 | `AF` | Auxiliary Carry | BCD carry between bit 3 and 4 (rarely used in 64-bit) |
| 6 | `ZF` | Zero Flag | `1` if result == `0` |
| 7 | `SF` | Sign Flag | Copy of the MSB of the result (`1` if negative in two's complement) |
| 10 | `DF` | Direction Flag | `0` = forward (`INC`), `1` = backward (`DEC`) for string ops (`STD`/`CLD`) |
| 11 | `OF` | Overflow Flag | **Signed** overflow (result wrapped past $+2^{n-1}-1$ or $-2^{n-1}$) |

**Signed vs Unsigned Overflow:**
Suppose 8-bit `AL = 0x7F` (+127 signed, 127 unsigned) and we run `add al, 1` -> `0x80`:
- Unsigned: `127 + 1 = 128` fits in `0..255` -> **`CF = 0`**
- Signed: `+127 + 1 = +128` overflows `-128..+127` (wrapped to `-128`) -> **`OF = 1`**, **`SF = 1`**

### 3.4 SIMD / Vector Registers
- `XMM0`–`XMM15` (128-bit, SSE/SSE2/SSE4)
- `YMM0`–`YMM15` (256-bit, AVX/AVX2 — `XMMn` is the lower 128 bits of `YMMn`)
- `ZMM0`–`ZMM31` (512-bit, AVX-512)
- Used for both **floating-point math** (scalar `float`/`double`) and **vectorized integer/FP operations**.

---

## 4. Memory Layout & Addressing Modes

### 4.1 Virtual Process Address Space
```text
High Addresses (User-space top, e.g., 0x7FFF_FFFF_FFFF)
┌──────────────────────────────────┐
│ Stack (grows DOWNWARD toward 0)  │  ◀── RSP
│   │                              │
│   ▼                              │
│                                  │
│   ▲                              │
│   │                              │
│ Heap (grows UPWARD via brk/mmap) │
├──────────────────────────────────┤
│ .bss   (uninitialized globals)   │
├──────────────────────────────────┤
│ .data  (initialized globals)     │
├──────────────────────────────────┤
│ .rodata (constants, strings)     │
├──────────────────────────────────┤
│ .text  (executable code)         │
└──────────────────────────────────┘
Low Addresses (0x0000_0000_0000 is unmapped -> NULL deref = segfault)
```

### 4.2 SIB Addressing (`[Base + Index * Scale + Displacement]`)
x86-64 supports a single unified memory addressing formula computed by the CPU's Address Generation Unit (AGU):

$$\text{Effective Address} = \text{Base} + (\text{Index} \times \text{Scale}) + \text{Displacement}$$

- **Base:** Any GPR (e.g., `RBP`, `RBX`, `RAX`) or `RIP` (when no index/scale).
- **Index:** Any GPR **except `RSP`**.
- **Scale:** `1`, `2`, `4`, or `8` only.
- **Displacement:** Signed 8-bit or 32-bit constant offset.

Examples:
```nasm
mov rax, 42                     ; Immediate -> Register
mov rax, rbx                    ; Register -> Register
mov rax, [rbx]                  ; Indirect dereference (*rbx)
mov rax, [rbx + 16]             ; Struct field access (rbx->field_at_16)
mov eax, [rdi + rcx*4]          ; Array indexing: int32_t arr[i] (rdi=arr, rcx=i)
mov rax, [rbp + rcx*8 - 32]     ; Local array on stack frame
mov rax, [rel my_global]        ; RIP-relative global access (PIC-safe)
```

> **Constraint:** x86 does **not** allow memory-to-memory `MOV` (e.g., `mov [rax], [rbx]` is illegal). One operand must be a register or immediate.

### 4.3 `MOV` vs `LEA` (Load Effective Address)
- `mov rax, [rbx + 8]` **dereferences** memory at `rbx + 8` and loads the value.
- `lea rax, [rbx + 8]` **does NOT touch memory**; it computes the address `rbx + 8` and places that number into `RAX`.

**Why engineers love `LEA`:**
1. Obtaining pointers (`&x` in C): `lea rdi, [rel msg]`
2. Fast 3-operand arithmetic in 1 cycle without modifying `RFLAGS`:
   ```nasm
   lea rax, [rdi + rdi*4]       ; rax = rdi * 5  (no MUL needed!)
   lea rdx, [rax + rbx + 16]    ; rdx = rax + rbx + 16 (3-term add in 1 instruction)
   ```

---

## 5. Core Instruction Set

### 5.1 Data Movement & Extension
- `MOV dst, src`: Copy data.
- `MOVZX dst, src`: **Zero-extend** smaller unsigned value into larger register (`movzx eax, byte [rsi]`).
- `MOVSX dst, src` / `MOVSXD dst, src`: **Sign-extend** smaller signed value (`movsx eax, word [rsi]`, `movsxd rax, edi`).
- `XCHG a, b`: Swap two operands. Note: `XCHG reg, [mem]` has an **implicit `LOCK` prefix** (expensive atomic!).
- `CMOVcc dst, src`: Conditional move (e.g., `cmovz rax, rbx`). Avoids branches! *(Only `reg, reg` or `reg, mem`; note memory operand is still read even if condition is false).*

### 5.2 Arithmetic
| Instruction | Operation | Notes |
| :--- | :--- | :--- |
| `ADD a, b` | `a += b` | Sets `CF, OF, SF, ZF, PF` |
| `SUB a, b` | `a -= b` | Sets flags |
| `INC a` / `DEC a` | `a += 1` / `a -= 1` | Updates `OF, SF, ZF, PF` — **preserves `CF`**! |
| `NEG a` | `a = -a` | Two's complement negate |
| `MUL r/m` | Unsigned `RDX:RAX = RAX * r/m` | 64x64 -> 128-bit result in `RDX:RAX` |
| `IMUL dst, src` | Signed `dst *= src` | 2-operand & 3-operand (`imul rax, rbx, 10`) forms exist |
| `DIV r/m` | Unsigned `RDX:RAX / r/m` | Quotient -> `RAX`, Remainder -> `RDX`. **Must zero `RDX` first!** |
| `IDIV r/m` | Signed `RDX:RAX / r/m` | **Must sign-extend `RAX` into `RDX` via `CQO` (or `CDQ` for 32-bit) first!** |

> **Division Trap:** Dividing by zero, or a quotient that overflows `RAX`, raises `#DE` (Divide Error exception / SIGFPE). Always initialize `RDX` (`xor edx, edx` for unsigned `DIV`, `cqo` for signed `IDIV`).

### 5.3 Bitwise & Shifts
- `AND`, `OR`, `XOR`, `NOT`: Bitwise logic (`NOT` affects **no flags**; `AND`/`OR`/`XOR` clear `CF` and `OF`).
- `SHL` / `SAL`: Logical/Arithmetic shift left (fills low bits with `0`; `CF` receives last shifted-out bit).
- `SHR`: **Logical** shift right (fills high bits with `0` — for **unsigned** divide by $2^k$).
- `SAR`: **Arithmetic** shift right (fills high bits with **sign bit** — for **signed** divide by $2^k$, rounding toward $-\infty$).
- `ROL` / `ROR`: Rotate bits around (no bits lost).
- `BSF` / `BSR` (or `TZCNT` / `LZCNT` / `POPCNT` on modern CPUs): Bit scanning and population count.

### 5.4 `CMP` vs `TEST`
- `CMP a, b`: Computes `a - b`, sets `RFLAGS`, **discards result**.
- `TEST a, b`: Computes `a & b`, sets `RFLAGS` (`ZF`, `SF`, `PF`), **discards result**.
  - Idiom to check if zero: `test rax, rax` + `jz label` (shorter/faster than `cmp rax, 0`).
  - Idiom to test a bitmask: `test al, 0x04` + `jnz bit_is_set`.

---

## 6. Control Flow & Branching

### 6.1 Conditional Jump Table (`Jcc`)
Always pick the jump matching the **signedness** of your data:

| Condition | Signed Jump | Unsigned Jump | Flags Checked |
| :--- | :--- | :--- | :--- |
| Equal (`==`) | `JE` / `JZ` | `JE` / `JZ` | `ZF == 1` |
| Not Equal (`!=`) | `JNE` / `JNZ` | `JNE` / `JNZ` | `ZF == 0` |
| Greater / Above (`>`) | `JG` / `JNLE` | `JA` / `JNBE` | Signed: `ZF==0 && SF==OF` / Unsigned: `CF==0 && ZF==0` |
| Greater or Equal (`>=`) | `JGE` / `JNL` | `JAE` / `JNB` | Signed: `SF==OF` / Unsigned: `CF==0` |
| Less / Below (`<`) | `JL` / `JNGE` | `JB` / `JNAE` | Signed: `SF!=OF` / Unsigned: `CF==1` |
| Less or Equal (`<=`) | `JLE` / `JNG` | `JBE` / `JNA` | Signed: `ZF==1 || SF!=OF` / Unsigned: `CF==1 || ZF==1` |
| Sign / Overflow / Carry | `JS`/`JNS`, `JO`/`JNO` | `JC`/`JNC` | Individual flag state |

> **Mnemonic:** **G**reater/**L**ess = **S**igned; **A**bove/**B**elow = **U**nsigned.

### 6.2 Structured Control Flow Patterns
**If / Else:**
```nasm
    cmp rax, rbx
    jle .else_branch
    ; then body
    jmp .endif
.else_branch:
    ; else body
.endif:
```

**Fast Do-While / Bottom-Tested Loop (preferred by compilers — 1 branch per iteration instead of 2):**
```nasm
    ; Sum elements of arr[0..rcx-1]
    xor eax, eax            ; sum = 0
    test rcx, rcx
    jz .done                ; guard count == 0
.loop:
    add eax, [rdi + rcx*4 - 4]
    dec rcx
    jnz .loop               ; faster than the legacy 'loop' instruction
.done:
```

**Switch Statement (Jump Table):**
For dense cases `0..N`, compilers range-check `cmp rdi, N; ja .default` then execute an indirect jump:
```nasm
    lea rax, [rel jump_table]
    jmp [rax + rdi*8]       ; O(1) dispatch
```

---

## 7. The Stack, Functions & Calling Conventions (ABI)

### 7.1 Stack Mechanics
- The stack grows **downward** (from high addresses to low addresses).
- `RSP` points to the **last pushed value** (top of stack).
- `PUSH x` $\equiv$ `sub rsp, 8` then `mov [rsp], x`
- `POP x` $\equiv$ `mov x, [rsp]` then `add rsp, 8`
- `CALL target` $\equiv$ pushes the return address (`RIP` of next instruction) onto the stack, then jumps to `target`.
- `RET` $\equiv$ pops the 8-byte return address off the stack into `RIP`.

### 7.2 Stack Frames & Alignment
Both Windows x64 and System V AMD64 ABIs require **`RSP` to be 16-byte aligned (`RSP % 16 == 0`) BEFORE a `CALL` instruction**.
- When `CALL` executes, it pushes an 8-byte return address, so at function entry **`RSP % 16 == 8`** (misaligned by 8).
- Pushing `RBP` (8 bytes) restores 16-byte alignment (`RSP % 16 == 0`)!
- Any local stack allocation (`sub rsp, N`) must keep `RSP` 16-byte aligned before making nested `CALL`s. (SSE/AVX aligned instructions like `movaps` will `#GP` crash if the stack is misaligned).

**Standard Prologue / Epilogue:**
```nasm
my_func:
    push rbp                ; save caller's frame pointer (RSP is now 16-byte aligned)
    mov  rbp, rsp           ; establish stack frame
    sub  rsp, 32            ; allocate locals (must be multiple of 16)
    ; ... function body ...
    mov  rsp, rbp           ; or 'leave' (mov rsp, rbp + pop rbp)
    pop  rbp
    ret
```
*(In optimized leaf functions or with `-fomit-frame-pointer`, `RBP` is often used as a normal callee-saved GPR).*

### 7.3 Calling Conventions Compared (ABI)

| Property | **Microsoft x64 (Windows)** | **System V AMD64 (Linux / macOS / BSD)** |
| :--- | :--- | :--- |
| Integer / Ptr Args 1–4 | `RCX, RDX, R8, R9` | `RDI, RSI, RDX, RCX, R8, R9` (Args 1–6) |
| Float / Double Args | `XMM0, XMM1, XMM2, XMM3` *(positional!)* | `XMM0`–`XMM7` *(independent of int count)* |
| Extra Args | Stack (right-to-left, above Shadow Space) | Stack (right-to-left) |
| **Shadow Space (Home Space)** | **32 bytes** (4 × 8B) **caller MUST allocate** on stack before `CALL` | **None** |
| **Red Zone** | **None** | **128 bytes** below `RSP` safe for leaf functions |
| Return Value | `RAX` (int/ptr), `XMM0` (float/double) | `RAX` (+`RDX` for 128-bit), `XMM0` (+`XMM1`) |
| **Volatile (Caller-saved)** | `RAX, RCX, RDX, R8–R11`, `XMM0–XMM5` | `RAX, RCX, RDX, RSI, RDI, R8–R11`, `XMM0–XMM15` |
| **Non-volatile (Callee-saved)** | `RBX, RBP, RDI, RSI, RSP, R12–R15`, **`XMM6–XMM15`** | `RBX, RBP, RSP, R12–R15` |
| Variadic Float Rule | Float args passed in **both** `XMMn` and matching `GPR` | `AL` = number of `XMM` vector registers used (`0..8`) |

> **Win64 Gotcha:** Even if a Windows function takes **0 or 1 argument**, the caller **must** still allocate 32 bytes of shadow space (`sub rsp, 32`) before `call`, and clean it up (`add rsp, 32`) after, keeping `RSP` 16-byte aligned! And `RDI`/`RSI` are **callee-saved** on Windows (unlike Linux).

---

## 8. OS Interaction: Syscalls, Windows API & C Interop

### 8.1 Linux x86-64 Syscalls (`syscall`)
User-mode programs invoke the kernel directly via the `syscall` instruction:
- `RAX`: Syscall number (e.g., `1` = `sys_write`, `60` = `sys_exit`)
- Arguments (up to 6): `RDI, RSI, RDX, R10, R8, R9` *(Notice `R10` replaces `RCX`!)*
- **Clobbered by `syscall`:** `RCX` (stores return `RIP`) and `R11` (stores `RFLAGS`).
- Return value: `RAX` (`-4095..-1` indicates `-errno`).

```nasm
; Linux Hello World (nasm -f elf64 hello.asm && ld hello.o -o hello)
global _start
section .rodata
    msg db "Hello, Linux!", 10
    len equ $ - msg
section .text
_start:
    mov rax, 1              ; sys_write
    mov rdi, 1              ; fd = stdout
    lea rsi, [rel msg]      ; buf
    mov rdx, len            ; count
    syscall

    mov rax, 60             ; sys_exit
    xor rdi, rdi            ; status = 0
    syscall
```

### 8.2 Windows x64 User-Mode Model (Win32 API / CRT)
On Windows, raw `syscall` numbers change across OS builds and are **not** a stable ABI. Programs call `ntdll.dll` / `kernel32.dll` / C runtime (`ucrt` / `msvcrt`) functions using the **Microsoft x64 ABI**:

```nasm
; Windows Hello World using C's puts & ExitProcess
; nasm -f win64 hello_win.asm -o hello_win.obj && gcc hello_win.obj -o hello_win.exe
default rel
global main
extern puts
extern ExitProcess

section .rdata
    msg db "Hello, Windows!", 0

section .text
main:
    sub rsp, 40             ; 32B shadow space + 8B to align RSP to 16B (since CALL pushed 8B)
    lea rcx, [rel msg]      ; Arg 1 in RCX
    call puts
    xor ecx, ecx            ; Exit code 0
    call ExitProcess
    ; (unreachable, but clean)
    add rsp, 40
    ret
```

### 8.3 Calling Assembly from C / C++
C declaration:
```c
// C side
extern int64_t dot_product(const int64_t *a, const int64_t *b, size_t n);
```
Assembly implementation (Windows x64: `a=RCX, b=RDX, n=R8`):
```nasm
global dot_product
section .text
dot_product:
    xor eax, eax            ; sum = 0
    test r8, r8
    jz .done
.loop:
    mov r9, [rcx]
    imul r9, [rdx]
    add rax, r9
    add rcx, 8
    add rdx, 8
    dec r8
    jnz .loop
.done:
    ret
```

---

## 9. Intermediate Idioms: Strings, Macros & PIC

### 9.1 Hardware String Instructions & `REP`
Use `RSI` (source) and `RDI` (destination), controlled by `DF` (`cld` = increment, `std` = decrement; ABIs require `DF = 0` on function entry/exit):
- `REP MOVSB`: Copies `RCX` bytes from `[RSI]` to `[RDI]` (modern CPUs use ERMSB — Enhanced `REP MOVSB` — internally optimizing large `memcpy`).
- `REP STOSB`: Fills `RCX` bytes at `[RDI]` with `AL` (`memset`).
- `REPE CMPSB` / `REPNE SCASB`: Compare / scan byte strings.

### 9.2 Structs & Macros in NASM
```nasm
struc Point
    .x: resq 1              ; offset 0
    .y: resq 1              ; offset 8
endstruc                    ; Point_size == 16

; Usage: mov rax, [rbx + Point.y]

%macro SAVE_REGS 1-*
    %rep %0
        push %1
        %rotate 1
    %endrep
%endmacro
```

### 9.3 Position-Independent Code (PIC) & ASLR
Modern OSes load binaries and shared libraries at randomized virtual addresses (**ASLR**). Hardcoded 64-bit absolute addresses break relocation or require load-time text relocations.
- **Always use `default rel`** in NASM so `[symbol]` emits `[rip + disp32]`.
- For jump tables or function pointers in `.rodata` (or `.text`), store **relative offsets** (`dd label - table_base`) rather than absolute pointers when building strict PIC shared objects (`.so` / `.dll`).

---

## 10. Advanced Systems, SIMD & Performance Engineering

### 10.1 SIMD Vectorization (SSE / AVX / AVX2)
SIMD executes one operation across multiple data lanes simultaneously:
- Suffixes:
  - `ss` = Scalar Single (`float`, 1 lane)
  - `sd` = Scalar Double (`double`, 1 lane)
  - `ps` = Packed Single (4×`float` in `XMM`, 8×`float` in `YMM`)
  - `pd` = Packed Double (2×`double` in `XMM`, 4×`double` in `YMM`)
  - `p` prefix on integer ops: `vpaddd` (packed 32-bit int add), `vpmulld`.
- **Alignment:** `MOVAPS` / `VMOVDQA` require 16/32-byte alignment (`#GP` otherwise); `MOVUPS` / `VMOVDQU` handle unaligned memory (virtually zero penalty on modern CPUs if not crossing cache lines).
- **AVX-SSE Transition Penalty:** Mixing 256-bit `VEX`-encoded AVX instructions with legacy non-VEX SSE instructions incurs stalls unless `VZEROUPPER` is called when exiting AVX code.

```nasm
; Add 8 floats in parallel using AVX: dst[0..7] = a[0..7] + b[0..7]
; Win64: rcx = dst, rdx = a, r8 = b
vmovups ymm0, [rdx]
vmovups ymm1, [r8]
vaddps  ymm0, ymm0, ymm1
vmovups [rcx], ymm0
vzeroupper
ret
```

### 10.2 Atomics, Lock-Free Programming & Memory Ordering
- **`LOCK` prefix:** Makes read-modify-write instructions (`LOCK XADD`, `LOCK CMPXCHG`, `LOCK INC`) atomic across all CPU cores (via cache-line locking in the MESI/MOESI coherence protocol, not a global bus lock unless misaligned across cache lines).
- **Compare-And-Swap (`LOCK CMPXCHG`):**
  ```nasm
  ; Atomically: if (*rdi == rax) { *rdi = rbx; ZF=1; } else { rax = *rdi; ZF=0; }
  lock cmpxchg [rdi], rbx
  ```
- **x86-TSO (Total Store Order) Memory Model:**
  - x86 is relatively strong: Loads are not reordered with loads; Stores are not reordered with stores; Stores are not reordered with older loads.
  - **HOWEVER:** A later **Load CAN be reordered before an earlier Store** (Store Buffer forwarding)!
  - Therefore: `MFENCE` (full barrier, or a `LOCK`ed dummy op like `lock add dword [rsp], 0`) is required to prevent StoreLoad reordering. `SFENCE` / `LFENCE` are mainly needed for non-temporal streaming stores (`MOVNTI`/`MOVNTPS`) or speculation barriers (`LFENCE` against Spectre v1).
- **False Sharing:** Two threads modifying *different* variables that happen to reside on the same **64-byte cache line** cause constant cache-line invalidation ("cache ping-pong"). Align per-thread hot data to 64 bytes (`align 64`).

### 10.3 Microarchitectural Optimization Principles
1. **Zeroing Idiom:** Use `xor eax, eax` instead of `mov rax, 0`. It is smaller (2 bytes vs 7/10) and the CPU's register renamer resolves it with **zero execution latency** and breaks prior dependency chains.
2. **Eliminate Branch Misprediction:** An unpredictable branch costs ~15–20 cycles of pipeline flush. Replace short conditional assignments with `CMOVcc`, `SETcc`, or bit-twiddling masks.
3. **Break Loop-Carried Dependency Chains:**
   - Bad: `add rax, [rsi]` in a tight loop (latency = 1 cycle per add, cannot overlap).
   - Good: Accumulate into 4 independent registers (`rax, rbx, rcx, rdx`) and sum them at the end — unlocks Instruction-Level Parallelism (ILP) across multiple ALU ports.
4. **Macro-Op Fusion:** Pairs like `cmp` + `jcc` or `test` + `jcc` fuse into a single internal $\mu\text{op}$ in modern x86 decoders. Keep `cmp`/`test` immediately adjacent to `jcc`.
5. **Avoid Partial Register & Store-to-Load Forwarding Stalls:** Don't write `AL` and immediately read `RAX`; don't store a 32-bit value and immediately load 64 bits from the same address.
6. **Cache Locality:** Sequential memory access triggers the hardware prefetcher; pointer chasing (linked lists) causes L3/DRAM latency stalls (~100–250+ cycles).

---

## 11. Kernel-Level Concepts, Security & Reverse Engineering

### 11.1 Privilege Rings & System Registers
- **Ring 0 (Kernel mode)** vs **Ring 3 (User mode)**: Controlled by the low 2 bits of `CS` (CPL = Current Privilege Level).
- **Control Registers (Ring 0 only):**
  - `CR0`: Protected mode (`PE`), paging enable (`PG`), write-protect (`WP`).
  - `CR2`: Faulting linear address on a Page Fault (`#PF`).
  - `CR3`: Physical base address of the current process's top-level **Page Table** (PML4/PML5). Switching `CR3` changes virtual address spaces (and flushes non-global TLB entries unless PCID is used).
  - `CR4`: PAE, SSE/AVX (`OSXSAVE`), SMEP/SMAP (preventing kernel from executing/reading user pages).
- **MSRs (Model-Specific Registers):** Accessed via `RDMSR` / `WRMSR` (used to configure `IA32_LSTAR` for the `syscall` kernel entry point, `FS`/`GS` base for Thread Local Storage via `SWAPGS`, etc.).

### 11.2 Interrupts, Exceptions & Context Switching
- **IDT (Interrupt Descriptor Table):** Maps vectors `0..255` (e.g., `#DE` divide error = 0, `#PF` page fault = 14, hardware IRQs) to kernel handlers.
- **CPU Exception Stack Frame:** On privilege transition (Ring 3 -> Ring 0), the CPU automatically pushes `SS, RSP, RFLAGS, CS, RIP` (and an error code for certain faults like `#PF`), then jumps to the IDT handler, which returns via `IRETQ`.
- **`SYSCALL` / `SYSRET`:** Fast user/kernel transition avoiding IDT overhead (saves `RIP` in `RCX`, `RFLAGS` in `R11`, jumps to `IA32_LSTAR`).

### 11.3 Binary Security Mitigations (and Why Assembly Reveals Them)
- **NX / DEP (`W^X`):** Memory pages are writable OR executable, never both — prevents executing shellcode injected on the stack/heap.
- **Stack Canaries (`__security_cookie` / `__stack_chk_guard`):** Random value placed between locals and saved `RBP`/`RIP`, checked before `RET` (loaded from `GS` on Windows or `FS:0x28` on Linux).
- **ASLR:** Randomizes image base, stack, heap, and shared library addresses.
- **ROP (Return-Oriented Programming):** Chaining existing executable code snippets ending in `ret` ("gadgets") when NX blocks injected code; mitigated by **CFI** and hardware shadow stacks (**Intel CET**).

### 11.4 Reverse Engineering & Debugging Workflow
- **Recognize function signatures quickly:**
  - Seeing `[rcx]`, `[rdx]`, `sub rsp, 28h` before calls -> **Windows x64**.
  - Seeing `[rdi]`, `[rsi]`, no shadow space -> **Linux/System V x64**.
- **Spot compiler optimizations:**
  - Division by constant `N` replaced by `IMUL` with a magic reciprocal + `SAR` (strength reduction).
  - `lea rax, [rdi + rdi*2]` -> multiplication by 3.
  - `sub rsp, ...` missing `push rbp` -> frame pointer omitted.
- **Essential Tools:**
  - **Assemblers:** `nasm`, `yasm`, `ml64` (MASM), `gas` / `as`
  - **Debuggers:** `x64dbg` / `WinDbg` (Windows), `gdb` / `lldb` (Linux/macOS)
  - **Disassemblers / Decompilers:** `objdump`, `dumpbin /disasm`, Ghidra, IDA, Binary Ninja

---

## 12. Common Pitfalls & Quick Reference

### Top 10 Assembly Bugs
1. **Stack misalignment:** Calling C/Win32/SSE functions when `RSP % 16 != 0` at `CALL` (remember `CALL` pushes 8 bytes, so inside a function `RSP` starts at `16k + 8`).
2. **Missing Win64 shadow space:** Calling a Windows function without reserving 32 bytes (`sub rsp, 32`) lets the callee overwrite your stack!
3. **Clobbering caller-saved registers:** Expecting `RAX, RCX, RDX, R8–R11` to survive a `CALL` (or `RCX`/`R11` to survive a Linux `syscall`).
4. **Corrupting callee-saved registers:** Modifying `RBX, RBP, R12–R15` (plus `RDI, RSI, XMM6–XMM15` on Win64) without saving/restoring them.
5. **Forgetting `RDX` before `DIV`/`IDIV`:** Causes random `#DE` crashes or garbage quotients.
6. **Mixing signed (`JG`/`JL`) and unsigned (`JA`/`JB`) jumps:** Especially when comparing pointers or sizes (`size_t`) vs signed `int`.
7. **Forgetting `default rel`:** Absolute memory operands fail under ASLR/PIE linking.
8. **Writing 32-bit vs 8/16-bit registers unintentionally:** `mov eax, 1` clears upper 32 bits of `RAX`; `mov al, 1` does NOT.
9. **Memory-to-memory `MOV`:** Illegal in x86; route through a scratch register.
10. **Unbalanced stack on early return:** Every `push` / `sub rsp` path must have a matching `pop` / `add rsp` before `ret`.

### Minimal Self-Contained Cheat Sheet
```nasm
; Zero register:          xor eax, eax
; Sign-extend RAX->RDX:   cqo
; Align stack in entry:   sub rsp, 8        ; (or sub rsp, 40 for Win64 shadow + align)
; Clear Direction Flag:   cld
; Check bit k:            bt rax, k         ; bit k -> CF (or test rax, (1<<k))
; Fast multiply by 9:     lea rax, [rax + rax*8]
; Conditional assign:     cmp rcx, rdx / cmovg rax, rbx
; Atomic increment:       lock inc qword [rdi]
```
