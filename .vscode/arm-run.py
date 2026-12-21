import sys
from elftools.elf.elffile import ELFFile
from unicorn import (
    Uc, UcError, UC_ARCH_ARM, UC_MODE_ARM,
    UC_HOOK_INTR, UC_HOOK_MEM_WRITE, UC_PROT_ALL,
)
from unicorn.arm_const import (
    UC_ARM_REG_R0, UC_ARM_REG_R1, UC_ARM_REG_R2, UC_ARM_REG_R3,
    UC_ARM_REG_R4, UC_ARM_REG_R5, UC_ARM_REG_R6, UC_ARM_REG_R7,
    UC_ARM_REG_R8, UC_ARM_REG_R9, UC_ARM_REG_R10, UC_ARM_REG_R11,
    UC_ARM_REG_R12, UC_ARM_REG_SP, UC_ARM_REG_LR, UC_ARM_REG_PC,
    UC_ARM_REG_CPSR,
)

PAGE_SIZE = 0x1000
STACK_BASE = 0x7F000000
STACK_SIZE = 0x00100000
STOP_ADDR = 0xFFFFFFFC
DE1_MMIO_BASE = 0xFF200000
DE1_MMIO_SIZE = 0x00001000


def page_align_down(addr: int) -> int:
    return addr & ~(PAGE_SIZE - 1)


def page_align_up(addr: int) -> int:
    return (addr + PAGE_SIZE - 1) & ~(PAGE_SIZE - 1)


def print_registers(mu: Uc) -> None:
    regs = [
        ("R0", UC_ARM_REG_R0), ("R1", UC_ARM_REG_R1),
        ("R2", UC_ARM_REG_R2), ("R3", UC_ARM_REG_R3),
        ("R4", UC_ARM_REG_R4), ("R5", UC_ARM_REG_R5),
        ("R6", UC_ARM_REG_R6), ("R7", UC_ARM_REG_R7),
        ("R8", UC_ARM_REG_R8), ("R9", UC_ARM_REG_R9),
        ("R10", UC_ARM_REG_R10), ("R11", UC_ARM_REG_R11),
        ("R12", UC_ARM_REG_R12), ("SP", UC_ARM_REG_SP),
        ("LR", UC_ARM_REG_LR), ("PC", UC_ARM_REG_PC),
    ]
    print("\n--- ARM Registers ---")
    for i in range(0, len(regs), 4):
        row = []
        for name, rid in regs[i:i + 4]:
            val = mu.reg_read(rid)
            row.append(f"{name:<3}= 0x{val:08X} ({val})")
        print("  " + "   ".join(row))
    cpsr = mu.reg_read(UC_ARM_REG_CPSR)
    n = (cpsr >> 31) & 1
    z = (cpsr >> 30) & 1
    c = (cpsr >> 29) & 1
    v = (cpsr >> 28) & 1
    print(f"  CPSR = 0x{cpsr:08X}  [N={n} Z={z} C={c} V={v}]")


def run_elf(elf_path: str) -> int:
    mu = Uc(UC_ARCH_ARM, UC_MODE_ARM)
    mapped_pages = set()

    def ensure_mapped(start: int, size: int) -> None:
        p_start = page_align_down(start)
        p_end = page_align_up(start + size)
        for addr in range(p_start, p_end, PAGE_SIZE):
            if addr not in mapped_pages:
                mu.mem_map(addr, PAGE_SIZE, UC_PROT_ALL)
                mapped_pages.add(addr)

    with open(elf_path, "rb") as f:
        elf = ELFFile(f)
        entry = elf.header["e_entry"]
        for seg in elf.iter_segments():
            if seg["p_type"] != "PT_LOAD":
                continue
            vaddr = seg["p_vaddr"]
            memsz = seg["p_memsz"]
            if memsz == 0:
                continue
            ensure_mapped(vaddr, memsz)
            data = seg.data()
            if data:
                mu.mem_write(vaddr, data)

    ensure_mapped(STACK_BASE, STACK_SIZE)
    ensure_mapped(STOP_ADDR & ~(PAGE_SIZE - 1), PAGE_SIZE)
    ensure_mapped(DE1_MMIO_BASE, DE1_MMIO_SIZE)

    def hook_mmio_write(uc: Uc, access: int, address: int, size: int, value: int, _user_data) -> None:
        if address == 0xFF200000:
            print(f"[MMIO LED] 0x{address:08X} <- 0x{value:08X} (0b{value & 0x3FF:010b})")
        elif address == 0xFF200020 or address == 0xFF200030:
            print(f"[MMIO 7-SEG] 0x{address:08X} <- 0x{value:08X}")
        else:
            print(f"[MMIO WRITE] 0x{address:08X} ({size}B) <- 0x{value:08X}")

    mu.hook_add(UC_HOOK_MEM_WRITE, hook_mmio_write, begin=DE1_MMIO_BASE, end=DE1_MMIO_BASE + DE1_MMIO_SIZE - 1)

    mu.reg_write(UC_ARM_REG_SP, STACK_BASE + STACK_SIZE - 0x1000)
    mu.reg_write(UC_ARM_REG_LR, STOP_ADDR)

    state = {"exit_code": 0, "exited": False}

    def hook_intr(uc: Uc, intno: int, _user_data) -> None:
        if intno != 2:  # SWI / SVC on ARM
            print(f"[ARM] Unhandled CPU interrupt #{intno}", file=sys.stderr)
            uc.emu_stop()
            return

        syscall = uc.reg_read(UC_ARM_REG_R7)
        if syscall == 1:  # sys_exit
            state["exit_code"] = uc.reg_read(UC_ARM_REG_R0)
            state["exited"] = True
            uc.emu_stop()
        elif syscall == 4:  # sys_write(fd, buf, count)
            fd = uc.reg_read(UC_ARM_REG_R0)
            buf = uc.reg_read(UC_ARM_REG_R1)
            count = uc.reg_read(UC_ARM_REG_R2)
            raw = bytes(uc.mem_read(buf, count))
            text = raw.decode("utf-8", errors="replace")
            if fd == 2:
                sys.stderr.write(text)
                sys.stderr.flush()
            else:
                sys.stdout.write(text)
                sys.stdout.flush()
            uc.reg_write(UC_ARM_REG_R0, count)
        elif syscall == 3:  # sys_read(fd, buf, count)
            buf = uc.reg_read(UC_ARM_REG_R1)
            count = uc.reg_read(UC_ARM_REG_R2)
            data = sys.stdin.buffer.read(count)
            uc.mem_write(buf, data)
            uc.reg_write(UC_ARM_REG_R0, len(data))
        else:
            print(f"[ARM] Unsupported syscall R7={syscall}", file=sys.stderr)
            uc.emu_stop()

    mu.hook_add(UC_HOOK_INTR, hook_intr)

    # Handle Thumb entry bit if LSB == 1
    start_pc = entry & ~1
    try:
        mu.emu_start(entry if (entry & 1) else start_pc, STOP_ADDR, count=10_000_000)
    except UcError as err:
        pc = mu.reg_read(UC_ARM_REG_PC)
        print(f"\n[ARM ERROR] {err} at PC=0x{pc:08X}", file=sys.stderr)
        print(
            "  Hint: Make sure _start ends with an exit syscall (MOV R7, #1 / SWI 0) "
            "so execution does not fall into data/literal-pool bytes.",
            file=sys.stderr,
        )
        print_registers(mu)
        return 1

    if not state["exited"]:
        state["exit_code"] = mu.reg_read(UC_ARM_REG_R0)

    print_registers(mu)
    return state["exit_code"]


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print("Usage: arm-run.py <program.elf>", file=sys.stderr)
        sys.exit(1)
    sys.exit(run_elf(sys.argv[1]))
