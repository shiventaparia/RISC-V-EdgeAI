# Baseline design

The core alternates between fetch and execute. Each port transfers on a rising edge with valid and ready asserted. Memory accepts aligned little-endian words. Byte strobes select the lanes to write. Reset is synchronous and returns the PC to zero. Only x0 has a guaranteed initial register value. Two combinational reads and a clocked write let one execute cycle consume both operands. The resulting register-to-register path through the multipliers needs timing analysis before choosing a pipeline depth.

The decoder covers RV32I integer arithmetic, upper immediates, jumps, branches, loads, stores and FENCE. FENCE needs no extra action because only one memory transfer is outstanding. EBREAK halts the simulation core cleanly. ECALL, unsupported encodings and misaligned accesses stop with fault asserted. There is no privileged trap handler, interrupt support or bus error channel.

## DOT4

Use the custom-0 opcode 0x0b, funct3 and funct7 zero, and standard R-type register fields. Each operand holds four signed bytes. Multiply matching lanes and sum into a signed 32-bit destination. Accumulate across words with ADD. The instruction leaves the register file at two read ports. Fusing accumulation into the instruction would require a third operand or separate accumulator state.

## Review exercise

Trace instructions at PCs 16 through 36 in [the program](../tb/core_tb.sv). In the first iteration the low byte of x2 is 0xfe, which represents -2. The first dot product is -8 + 6 - 6 + 4 = -4. In the second iteration four products of (-128) times (-128) sum to 65536. A signed 17-bit sum would overflow by one. The final x31 is 65532. Changing the delayed memory handshakes should change latency while preserving that answer and the four stores.

## Workload

Start with six-axis MPU6050 windows for activity recognition. Keep real recordings out of Git. Split by recording session before windowing and fit quantization scales on training data only. Compare bit-exact scalar RV32I and DOT4 outputs on identical packed inputs, including packing and memory costs. Measure elapsed cycles and post-route clock frequency before reporting speedup.

[RISC-V RV32I specification](https://docs.riscv.org/reference/isa/unpriv/rv32)

## Microbenchmark

The testbench replays the packed loop ending at PC 44 and executes a scalar shift/add loop ending at PC 68. Both read the same eight signed byte pairs and write one result. Counts include fetch stalls, data stalls and EBREAK. The scalar loop exits early based on the multiplier. The periodic memory stalls start in the same phase for each program. These counts describe one synthetic example only.
