"""Golden RV32I + custom DOT4 ISS, compliance generator, and random diff suite."""
from __future__ import annotations

import argparse
from pathlib import Path
from random import Random

MASK32 = 0xFFFFFFFF
EBREAK = 0x00100073
ECALL = 0x00000073
DOT4_OPCODE = 0x0B


def s32(v: int) -> int:
    v &= MASK32
    return v - 0x100000000 if v & 0x80000000 else v


def u32(v: int) -> int:
    return v & MASK32


def s8(v: int) -> int:
    v &= 0xFF
    return v - 256 if v & 0x80 else v


def s16(v: int) -> int:
    v &= 0xFFFF
    return v - 65536 if v & 0x8000 else v


def dot4_eval(a: int, b: int) -> int:
    return u32(sum(s8(a >> (8 * i)) * s8(b >> (8 * i)) for i in range(4)))


def encode_r(op: int, f3: int, f7: int, rd: int, rs1: int, rs2: int) -> int:
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def encode_i(op: int, f3: int, rd: int, rs1: int, imm: int) -> int:
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def encode_s(f3: int, rs1: int, rs2: int, imm: int) -> int:
    imm &= 0xFFF
    return (((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1F) << 7) | 0x23


def encode_b(f3: int, rs1: int, rs2: int, imm: int) -> int:
    bits = imm & 0x1FFF
    return (
        (((bits >> 12) & 1) << 31)
        | (((bits >> 5) & 0x3F) << 25)
        | (rs2 << 20)
        | (rs1 << 15)
        | (f3 << 12)
        | (((bits >> 1) & 0xF) << 8)
        | (((bits >> 11) & 1) << 7)
        | 0x63
    )


def encode_u(op: int, rd: int, imm20: int) -> int:
    return ((imm20 & 0xFFFFF) << 12) | (rd << 7) | op


def encode_j(rd: int, imm: int) -> int:
    bits = imm & 0x1FFFFF
    return (
        (((bits >> 20) & 1) << 31)
        | (((bits >> 1) & 0x3FF) << 21)
        | (((bits >> 11) & 1) << 20)
        | (((bits >> 12) & 0xFF) << 12)
        | (rd << 7)
        | 0x6F
    )


class RV32ISS:
    def __init__(self, rom_words: int = 1024, ram_words: int = 256):
        self.rom = [EBREAK] * rom_words
        self.ram = bytearray(ram_words * 4)
        self.regs = [0] * 32
        self.pc = 0
        self.halted = False
        self.fault = False

    def load_rom(self, words: list[int]) -> None:
        if len(words) > len(self.rom):
            raise ValueError(f"Program length {len(words)} exceeds ROM {len(self.rom)}")
        for i, w in enumerate(words):
            self.rom[i] = u32(w)

    def read_ram(self, addr: int, f3: int) -> int:
        if addr < 0 or addr + {0: 1, 1: 2, 2: 4, 4: 1, 5: 2}[f3] > len(self.ram):
            raise IndexError(f"RAM read out of bounds: {addr:#x}")
        if f3 == 0:
            return u32(s8(self.ram[addr]))
        if f3 == 4:
            return self.ram[addr]
        if f3 == 1:
            return u32(s16(int.from_bytes(self.ram[addr : addr + 2], "little")))
        if f3 == 5:
            return int.from_bytes(self.ram[addr : addr + 2], "little")
        return int.from_bytes(self.ram[addr : addr + 4], "little")

    def write_ram(self, addr: int, f3: int, val: int) -> tuple[int, int, int]:
        aligned = addr & ~3
        shift = (addr & 3) * 8
        strb = ({0: 1, 1: 3, 2: 15}[f3]) << (addr & 3)
        wdata = u32(val << shift)
        nbytes = {0: 1, 1: 2, 2: 4}[f3]
        if addr < 0 or addr + nbytes > len(self.ram):
            raise IndexError(f"RAM write out of bounds: {addr:#x}")
        for i in range(nbytes):
            self.ram[addr + i] = (val >> (8 * i)) & 0xFF
        return aligned, strb, wdata

    def step(self) -> dict:
        if self.halted:
            raise RuntimeError("Stepping halted ISS")
        idx = self.pc >> 2
        if self.pc & 3 or idx < 0 or idx >= len(self.rom):
            self.halted = True
            self.fault = True
            return {"pc": self.pc, "insn": 0, "halt": 1, "fault": 1}
        insn = self.rom[idx]
        op = insn & 0x7F
        rd = (insn >> 7) & 0x1F
        f3 = (insn >> 12) & 0x7
        rs1 = (insn >> 15) & 0x1F
        rs2 = (insn >> 20) & 0x1F
        f7 = (insn >> 25) & 0x7F
        a = self.regs[rs1]
        b = self.regs[rs2]
        next_pc = u32(self.pc + 4)
        we = 0
        wdata = 0
        se = 0
        saddr = 0
        sstrb = 0
        sdata = 0
        fault = False
        halt = False

        if insn == EBREAK:
            halt = True
        elif insn == ECALL:
            halt = True
            fault = True
        elif op == 0x37:  # LUI
            we, wdata = 1, u32(insn & 0xFFFFF000)
        elif op == 0x17:  # AUIPC
            we, wdata = 1, u32(self.pc + (insn & 0xFFFFF000))
        elif op == 0x6F:  # JAL
            imm = ((insn >> 31) & 1) << 20 | ((insn >> 12) & 0xFF) << 12 | ((insn >> 20) & 1) << 11 | ((insn >> 21) & 0x3FF) << 1
            if imm & (1 << 20):
                imm -= 1 << 21
            target = u32(self.pc + imm)
            if target & 3:
                halt, fault = True, True
            else:
                we, wdata, next_pc = 1, u32(self.pc + 4), target
        elif op == 0x67 and f3 == 0:  # JALR
            imm = (insn >> 20) & 0xFFF
            if imm & 0x800:
                imm -= 4096
            target = u32(a + imm) & ~1
            if target & 3:
                halt, fault = True, True
            else:
                we, wdata, next_pc = 1, u32(self.pc + 4), target
        elif op == 0x63 and f3 not in (2, 3):  # BRANCH
            imm = ((insn >> 31) & 1) << 12 | ((insn >> 7) & 1) << 11 | ((insn >> 25) & 0x3F) << 5 | ((insn >> 8) & 0xF) << 1
            if imm & (1 << 12):
                imm -= 1 << 13
            taken = {
                0: a == b,
                1: a != b,
                4: s32(a) < s32(b),
                5: s32(a) >= s32(b),
                6: a < b,
                7: a >= b,
            }[f3]
            if taken:
                target = u32(self.pc + imm)
                if target & 3:
                    halt, fault = True, True
                else:
                    next_pc = target
        elif op == 0x03 and f3 in (0, 1, 2, 4, 5):  # LOAD
            imm = (insn >> 20) & 0xFFF
            if imm & 0x800:
                imm -= 4096
            addr = u32(a + imm)
            if (f3 in (1, 5) and (addr & 1)) or (f3 == 2 and (addr & 3)):
                halt, fault = True, True
            else:
                we, wdata = 1, self.read_ram(addr, f3)
        elif op == 0x23 and f3 in (0, 1, 2):  # STORE
            imm = ((insn >> 25) << 5) | ((insn >> 7) & 0x1F)
            if imm & 0x800:
                imm -= 4096
            addr = u32(a + imm)
            if (f3 == 1 and (addr & 1)) or (f3 == 2 and (addr & 3)):
                halt, fault = True, True
            else:
                se = 1
                saddr, sstrb, sdata = self.write_ram(addr, f3, b)
        elif op == 0x13:  # OP-IMM
            imm_raw = (insn >> 20) & 0xFFF
            imm = imm_raw - 4096 if imm_raw & 0x800 else imm_raw
            sh = imm_raw & 0x1F
            if f3 == 1 and f7 != 0:
                halt, fault = True, True
            elif f3 == 5 and f7 not in (0, 0x20):
                halt, fault = True, True
            else:
                we = 1
                wdata = u32(
                    {
                        0: a + imm,
                        1: a << sh,
                        2: int(s32(a) < imm),
                        3: int(a < u32(imm)),
                        4: a ^ u32(imm),
                        5: (s32(a) >> sh) if f7 == 0x20 else (a >> sh),
                        6: a | u32(imm),
                        7: a & u32(imm),
                    }[f3]
                )
        elif op == 0x33 and (f7 == 0 or (f7 == 0x20 and f3 in (0, 5))):  # OP
            sh = b & 0x1F
            we = 1
            wdata = u32(
                {
                    0: (a - b) if f7 == 0x20 else (a + b),
                    1: a << sh,
                    2: int(s32(a) < s32(b)),
                    3: int(a < b),
                    4: a ^ b,
                    5: (s32(a) >> sh) if f7 == 0x20 else (a >> sh),
                    6: a | b,
                    7: a & b,
                }[f3]
            )
        elif op == 0x0F and f3 == 0:  # FENCE
            pass
        elif op == DOT4_OPCODE and f3 == 0 and f7 == 0:  # DOT4
            we, wdata = 1, dot4_eval(a, b)
        else:
            halt, fault = True, True

        rec_we = 1 if (we and rd != 0 and not halt) else 0
        if rec_we:
            self.regs[rd] = wdata
        self.regs[0] = 0
        cur_pc = self.pc
        if halt:
            self.halted = True
            self.fault = fault
        else:
            self.pc = next_pc
        return {
            "pc": cur_pc,
            "insn": insn,
            "we": rec_we,
            "rd": rd if rec_we else 0,
            "wdata": wdata if rec_we else 0,
            "se": se if not halt else 0,
            "saddr": saddr if (se and not halt) else 0,
            "sstrb": sstrb if (se and not halt) else 0,
            "sdata": sdata if (se and not halt) else 0,
            "halt": int(halt),
            "fault": int(fault),
        }

    def run(self, max_steps: int = 5000) -> list[dict]:
        trace = []
        for _ in range(max_steps):
            rec = self.step()
            trace.append(rec)
            if rec["halt"]:
                return trace
        raise RuntimeError(f"ISS exceeded {max_steps} steps without halting")


def build_compliance_program() -> list[int]:
    """Deterministic RV32I + DOT4 self-checking & full-coverage program."""
    code: list[int] = []

    def emit(w: int) -> int:
        idx = len(code)
        code.append(u32(w))
        return idx

    def li(rd: int, val: int) -> None:
        val = u32(val)
        lo = val & 0xFFF
        hi = (val >> 12) & 0xFFFFF
        if lo & 0x800:
            hi = (hi + 1) & 0xFFFFF
            lo -= 4096
        if hi:
            emit(encode_u(0x37, rd, hi))
            if lo:
                emit(encode_i(0x13, 0, rd, rd, lo))
        else:
            emit(encode_i(0x13, 0, rd, 0, lo))

    # x0 immutability across ALU, upper-imm, load, dot4
    emit(encode_i(0x13, 0, 0, 0, -1))
    emit(encode_u(0x37, 0, 0xABCDE))
    emit(encode_u(0x17, 0, 0x12345))
    emit(encode_r(DOT4_OPCODE, 0, 0, 0, 0, 0))

    # Boundary constants
    li(1, 0x00000000)
    li(2, 0xFFFFFFFF)
    li(3, 0x7FFFFFFF)
    li(4, 0x80000000)
    li(5, 0x80808080)
    li(6, 0x7F7F7F7F)
    li(7, 0x04FD02FE)
    li(8, 0x01020304)

    # Full OP and OP-IMM coverage (ADD/SUB/SLL/SLT/SLTU/XOR/SRL/SRA/OR/AND)
    for f3 in range(8):
        for rs1, rs2 in ((1, 2), (2, 3), (3, 4), (4, 2), (7, 8)):
            emit(encode_r(0x33, f3, 0, 10, rs1, rs2))
            if f3 in (0, 5):
                emit(encode_r(0x33, f3, 0x20, 11, rs1, rs2))
    for imm in (0, 1, 15, 31):
        emit(encode_i(0x13, 1, 12, 4, imm))
        emit(encode_i(0x13, 5, 13, 4, imm))
        emit(encode_i(0x13, 5, 14, 4, imm | 0x400))  # SRAI
    for imm in (-2048, -1, 0, 1, 2047):
        for f3 in (0, 2, 3, 4, 6, 7):
            emit(encode_i(0x13, f3, 15, 4, imm))

    # AUIPC + FENCE
    emit(encode_u(0x17, 16, 0x00010))
    emit(encode_i(0x0F, 0, 0, 0, 0x0FF))

    # DOT4 signed extremes, zero, RAW/WAW chains, back-to-back burst
    emit(encode_r(DOT4_OPCODE, 0, 0, 17, 5, 5))   # +65536
    emit(encode_r(DOT4_OPCODE, 0, 0, 18, 5, 6))   # -65024
    emit(encode_r(DOT4_OPCODE, 0, 0, 19, 6, 6))   # +64516
    emit(encode_r(DOT4_OPCODE, 0, 0, 20, 7, 8))   # -4
    emit(encode_r(DOT4_OPCODE, 0, 0, 21, 17, 20)) # dependent RAW
    emit(encode_r(DOT4_OPCODE, 0, 0, 22, 1, 2))   # zero
    emit(encode_r(0x33, 0, 0, 23, 17, 18))        # +512

    # Memory byte/half/word stores and loads at every offset (0..3)
    li(24, 0x11223344)
    li(25, 0x89ABCDEF)
    emit(encode_s(2, 0, 24, 0))
    emit(encode_s(2, 0, 25, 4))
    emit(encode_s(0, 0, 2, 9))     # sb -1 at byte 9
    emit(encode_s(0, 0, 7, 10))    # sb 0xfe at byte 10
    emit(encode_s(1, 0, 2, 12))    # sh 0xffff at 12
    emit(encode_s(1, 0, 5, 14))    # sh 0x8080 at 14
    for off in range(4):
        emit(encode_i(0x03, 0, 26, 0, off))      # lb
        emit(encode_i(0x03, 4, 27, 0, off))      # lbu
    for off in (0, 2, 4, 6, 12, 14):
        emit(encode_i(0x03, 1, 28, 0, off))      # lh
        emit(encode_i(0x03, 5, 29, 0, off))      # lhu
    for off in (0, 4, 8, 12):
        emit(encode_i(0x03, 2, 30, 0, off))      # lw
    # Load-use hazard into DOT4 and into store
    emit(encode_i(0x03, 2, 26, 0, 4))
    emit(encode_r(DOT4_OPCODE, 0, 0, 27, 26, 5))
    emit(encode_s(2, 0, 27, 16))
    # Byte/half stores followed by word readback
    emit(encode_s(0, 0, 6, 20))
    emit(encode_s(0, 0, 5, 21))
    emit(encode_s(1, 0, 8, 22))
    emit(encode_i(0x03, 2, 28, 0, 20))

    # All 6 branch ops: both taken (skip trap) and not-taken (fall through)
    emit(encode_i(0x13, 0, 31, 0, 0))
    for f3, rs1, rs2 in (
        (0, 1, 1), (1, 1, 2), (4, 4, 3), (5, 3, 4), (6, 1, 2), (7, 2, 1)
    ):
        emit(encode_b(f3, rs1, rs2, 8))  # taken -> skip ECALL
        emit(ECALL)
    for f3, rs1, rs2 in (
        (0, 1, 2), (1, 1, 1), (4, 3, 4), (5, 4, 3), (6, 2, 1), (7, 1, 2)
    ):
        emit(encode_b(f3, rs1, rs2, 8))  # not taken -> executes ADDI
        emit(encode_i(0x13, 0, 31, 31, 1))

    # Backward branch loop (4 iterations accumulating DOT4)
    emit(encode_i(0x13, 0, 29, 0, 0))
    emit(encode_i(0x13, 0, 30, 0, 4))
    loop_top = len(code)
    emit(encode_r(DOT4_OPCODE, 0, 0, 28, 7, 8))
    emit(encode_r(0x33, 0, 0, 29, 29, 28))
    emit(encode_i(0x13, 0, 30, 30, -1))
    emit(encode_b(1, 30, 0, (loop_top - len(code)) * 4))
    emit(encode_s(2, 0, 29, 24))

    # JAL + JALR (clearing bit 0!)
    emit(encode_j(31, 8))                # jump over ECALL
    emit(ECALL)
    auipc_idx = len(code)
    emit(encode_u(0x17, 28, 0))          # x28 = PC of this AUIPC
    emit(encode_i(0x67, 0, 29, 28, 13))  # target = (auipc + 13) & ~1 = auipc + 12 (skips ECALL!)
    emit(ECALL)
    assert len(code) - auipc_idx == 3

    emit(EBREAK)
    return code


def build_random_program(seed: int = 20261228, count: int = 512) -> list[int]:
    """Mixed RV32I + DOT4 + load/store + branch sequence with hazards."""
    rng = Random(seed)
    code: list[int] = []
    # Seed all registers x1..x31 with diverse signed values (including extremes)
    specials = [0, -1, 0x7FFFFFFF, 0x80000000, 0x80808080, 0x7F7F7F7F, 0x04FD02FE, 0x01020304]
    for rd in range(1, 32):
        val = specials[rd - 1] if rd - 1 < len(specials) else rng.randrange(0, 1 << 32)
        hi = ((val + 0x800) >> 12) & 0xFFFFF
        lo = val & 0xFFF
        lo = lo - 4096 if lo & 0x800 else lo
        code.append(encode_u(0x37, rd, hi))
        if rd >= 1 and lo:
            code.append(encode_i(0x13, 0, rd, rd, lo))
    # Initialize 64 bytes of RAM at 0..63 so loads never read X
    for w in range(16):
        code.append(encode_s(2, 0, (w % 31) + 1, w * 4))

    for i in range(count):
        kind = rng.choice(["alu_r", "alu_i", "dot4", "dot4", "load", "store", "lui", "auipc", "fence", "branch"])
        rd = rng.randrange(0, 32)
        rs1 = rng.randrange(0, 32)
        rs2 = rng.randrange(0, 32)
        if kind == "alu_r":
            f3 = rng.randrange(8)
            f7 = 0x20 if (f3 in (0, 5) and rng.randrange(2)) else 0
            code.append(encode_r(0x33, f3, f7, rd, rs1, rs2))
        elif kind == "alu_i":
            f3 = rng.randrange(8)
            if f3 in (1, 5):
                imm = rng.randrange(32) | (0x400 if (f3 == 5 and rng.randrange(2)) else 0)
            else:
                imm = rng.randint(-2048, 2047)
            code.append(encode_i(0x13, f3, rd, rs1, imm))
        elif kind == "dot4":
            code.append(encode_r(DOT4_OPCODE, 0, 0, rd, rs1, rs2))
        elif kind == "load":
            f3 = rng.choice([0, 1, 2, 4, 5])
            align = 1 if f3 in (0, 4) else (2 if f3 in (1, 5) else 4)
            off = rng.randrange(0, 64, align)
            code.append(encode_i(0x03, f3, rd, 0, off))
        elif kind == "store":
            f3 = rng.choice([0, 1, 2])
            align = 1 if f3 == 0 else (2 if f3 == 1 else 4)
            off = rng.randrange(0, 64, align)
            code.append(encode_s(f3, 0, rs2, off))
        elif kind == "lui":
            code.append(encode_u(0x37, rd, rng.randrange(1 << 20)))
        elif kind == "auipc":
            code.append(encode_u(0x17, rd, rng.randrange(1 << 20)))
        elif kind == "fence":
            code.append(encode_i(0x0F, 0, 0, 0, 0x0FF))
        elif kind == "branch":
            f3 = rng.choice([0, 1, 4, 5, 6, 7])
            # Forward skip over 1 harmless NOP/ADDI so termination is guaranteed
            code.append(encode_b(f3, rs1, rs2, 8))
            code.append(encode_i(0x13, 0, rd, rs1, 1))
    code.append(EBREAK)
    return code


def write_suite(out_dir: Path, name: str, program: list[int], max_steps: int = 5000) -> int:
    out_dir.mkdir(parents=True, exist_ok=True)
    iss = RV32ISS(rom_words=max(1024, len(program) + 4), ram_words=256)
    iss.load_rom(program)
    trace = iss.run(max_steps=max_steps)
    if any(r["fault"] for r in trace):
        bad = next(r for r in trace if r["fault"])
        raise AssertionError(f"Suite {name} faulted in golden ISS at PC={bad['pc']:#x}, insn={bad['insn']:#x}")
    rom_padded = program + [EBREAK] * (1024 - len(program))
    (out_dir / f"{name}_rom.hex").write_text(
        "".join(f"{w:08x}\n" for w in rom_padded), encoding="ascii"
    )
    lines = []
    for r in trace:
        if r["halt"]:
            continue
        lines.append(
            f"{r['pc']:08x} {r['we']} {r['rd']:02x} {r['wdata']:08x} "
            f"{r['se']} {r['saddr']:08x} {r['sstrb']:x} {r['sdata']:08x}"
        )
    (out_dir / f"{name}_trace.txt").write_text("\n".join(lines) + "\n", encoding="ascii")
    (out_dir / f"{name}_meta.txt").write_text(
        f"{len(lines)} {trace[-1]['pc']:08x}\n", encoding="ascii"
    )
    print(f"Generated {name}: {len(program)} insns, {len(lines)} retired steps, halt PC={trace[-1]['pc']:#x}")
    return len(lines)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=Path("build/diff"))
    parser.add_argument("--seed", type=int, default=20261228)
    parser.add_argument("--random-count", type=int, default=512)
    args = parser.parse_args()
    write_suite(args.out, "compliance", build_compliance_program())
    write_suite(args.out, "random", build_random_program(args.seed, args.random_count))


if __name__ == "__main__":
    main()
