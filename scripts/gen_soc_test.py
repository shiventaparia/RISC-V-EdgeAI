"""Generate the MMIO SoC IRQ + UART + DOT4 + CSR smoke program."""
from __future__ import annotations

from pathlib import Path
from rv32_iss import EBREAK, encode_b, encode_i, encode_r, encode_s, encode_u, u32

ROOT = Path(__file__).resolve().parents[1]


def csr(op_f3: int, rd: int, csr_addr: int, rs1_or_imm: int) -> int:
    return (csr_addr << 20) | (rs1_or_imm << 15) | (op_f3 << 12) | (rd << 7) | 0x73


def build_soc_program() -> list[int]:
    code: list[int] = []
    # Main at 0x00, ISR placed at 0x80 (32 words later).
    # x1 = MMIO base 0x1000_0000
    # x2 = handled count
    # x3 = target count (2)
    # x4 = CSR scratch / mcycle
    code.append(encode_u(0x37, 1, 0x10000))        # lui x1, 0x10000
    code.append(encode_i(0x13, 0, 2, 0, 0))        # li x2, 0
    code.append(encode_i(0x13, 0, 3, 0, 2))        # li x3, 2
    code.append(encode_i(0x13, 0, 4, 0, 0x80))     # li x4, 0x80 (ISR addr)
    code.append(csr(1, 0, 0x305, 4))               # csrw mtvec, x4
    code.append(encode_u(0x37, 4, 0x00001))        # x4 = 0x1000
    code.append(encode_i(0x13, 0, 4, 4, -2048))    # x4 = 0x800 (MEIE bit 11)
    code.append(csr(1, 0, 0x304, 4))               # csrw mie, x4
    code.append(csr(5, 0, 0x300, 8))               # csrsi mstatus, 8 (MIE)
    # Wait loop until handled == 2
    wait_idx = len(code)
    code.append(encode_b(1, 2, 3, 0))              # placeholder bne x2, x3, wait
    code[wait_idx] = encode_b(1, 2, 3, 0)          # offset 0 branches back onto itself when IRQ returns? No!
    # Wait: use self-loop to wait_idx; when IRQ runs and bumps x2 to 2, mret returns to wait_idx and falls through!
    code[wait_idx] = encode_b(1, 2, 3, 0)
    # Check mcycle (0xb00) and minstret (0xb02) and store to SRAM 0x10000
    code.append(csr(2, 5, 0xb00, 0))               # csrr x5, mcycle
    code.append(csr(2, 6, 0xb02, 0))               # csrr x6, minstret
    code.append(encode_u(0x37, 7, 0x00010))        # lui x7, 0x10 (SRAM 0x10000)
    code.append(encode_s(2, 7, 5, 0))              # sw x5, 0(x7)
    code.append(encode_s(2, 7, 6, 4))              # sw x6, 4(x7)
    code.append(EBREAK)

    # Pad to word index 32 (byte address 0x80)
    if len(code) > 32:
        raise RuntimeError("Main exceeded 0x80")
    code.extend([0x00000013] * (32 - len(code)))

    # ISR at 0x80:
    # Read feature words 0 and 1 from MMIO (0x1000_0010, 0x1000_0014)
    code.append(encode_i(0x03, 2, 10, 1, 0x10))    # lw x10, 0x10(x1)
    code.append(encode_i(0x03, 2, 11, 1, 0x14))    # lw x11, 0x14(x1)
    code.append(encode_u(0x37, 12, 0x01010))       # x12 = 0x01010000
    code.append(encode_i(0x13, 0, 12, 12, 0x101))  # x12 = 0x01010101
    code.append(encode_r(0x0B, 0, 0, 13, 10, 12))  # dot4 x13, x10, x12
    code.append(encode_r(0x0B, 0, 0, 14, 11, 12))  # dot4 x14, x11, x12
    code.append(encode_r(0x33, 0, 0, 13, 13, 14))  # add x13, x13, x14
    code.append(encode_i(0x13, 7, 13, 13, 7))      # andi x13, x13, 7 (class 0..7)
    code.append(encode_i(0x13, 6, 14, 13, 8))      # ori x14, x13, 8  (LD3 valid)
    code.append(encode_s(2, 1, 14, 0x00))          # sw x14, 0x00(x1) -> LED
    # Transmit ASCII digit ('0' + cls) over UART TX (0x1000_0004)
    code.append(encode_i(0x13, 0, 15, 13, 48))     # addi x15, x13, '0'
    uart_wait = len(code)
    code.append(encode_i(0x03, 2, 16, 1, 0x04))    # lw x16, 0x04(x1) (tx_busy)
    code.append(encode_b(1, 16, 0, (uart_wait - (len(code))) * 4))
    code.append(encode_s(2, 1, 15, 0x04))          # sw x15, 0x04(x1) -> UART TX
    # Ack IMU IRQ (write 1 to 0x1000_0008), bump handled count, mret
    code.append(encode_i(0x13, 0, 16, 0, 1))
    code.append(encode_s(2, 1, 16, 0x08))
    code.append(encode_i(0x13, 0, 2, 2, 1))        # addi x2, x2, 1
    code.append(0x30200073)                        # mret

    return code + [EBREAK] * (1024 - len(code))


def main() -> None:
    out = ROOT / "build" / "soc"
    out.mkdir(parents=True, exist_ok=True)
    words = build_soc_program()
    (out / "soc_prog.hex").write_text("".join(f"{u32(w):08x}\n" for w in words), encoding="ascii")
    (out / "soc_data.hex").write_text("00000000\n" * 1024, encoding="ascii")
    print(f"Generated SoC test image in {out}")


if __name__ == "__main__":
    main()
