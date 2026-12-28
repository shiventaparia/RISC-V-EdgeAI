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

## Pipelined DOT4

`rv32_core` retains the baseline behavior by default. With `PIPELINED_DOT4=1`, the core uses the returning instruction's source indices and latches both register values on the accepted fetch edge. No other instruction can write on that edge. Incoming instruction data may change after acceptance. Operand capture moves the distributed register read off the store, branch and writeback paths.

[The accelerator](../rtl/dot4_pipe.sv) accepts one pair of words per clock when used independently. Stage one captures both operands. Stage two registers four signed 16-bit products. Two 17-bit sums feed an 18-bit final sum, sign extended to 32 bits. When `USE_DSP=1` Vivado is asked to use DSPs for the products. The implementation script checks the mapped count. The LUT mode requests fabric multiplication. Both modes have the same handshake.

| Execute edge | Action in the fetch/execute core |
| --- | --- |
| E | Accept DOT4 operands once, set pending, hold PC and instruction |
| E+1 | Register products and assert output valid after the edge |
| E+2 | Write the result once and advance PC |

Reset clears both validity stages and the pending flag, suppressing architectural writes. The blocking CPU issues only one DOT4 at a time. The two additional clocks per instruction explain the 36 to 40 cycle change in the always-ready test. Under periodic stalls, the extra work instead changes the wait time before subsequent transfers. Both packed programs finish in 60 cycles.

## Optional performance counters

Set `PERF_COUNTERS=1` on `rv32_core`. The only accepted CSR instruction is `csrrs rd, csr, x0` for these six project-local read-only addresses. This is a small diagnostic interface. Standard machine CSRs, writes and other CSR operations remain unsupported.

| CSR | Event counted |
| --- | --- |
| 0xcc0 | Active clocks, including the stopping edge |
| 0xcc1 | Successfully retired instructions including stores, branches, fences and counter reads |
| 0xcc2 | Retired DOT4 operations |
| 0xcc3 | Fetch request waiting for ready |
| 0xcc4 | Data request waiting for ready |
| 0xcc5 | Executing legal DOT4 awaiting a valid result |

Each 32-bit counter clears on synchronous reset, wraps naturally and freezes while halted. Reads sample the count before the read itself retires. EBREAK and faults do not retire. A pipelined DOT4 contributes two wait clocks. [The directed test](../tb/perf_tb.sv) checks known delays, reset, freeze and illegal accesses.

## Five-stage CPU

[rv32_pipe5](../rtl/rv32_pipe5.sv) is an independent implementation with the original bus ports. It shares the decoder, ALU, register file and pipelined DOT4. It implements the baseline instruction set without the optional counter CSRs.

1. **IF** presents the next instruction address until a transfer. It avoids speculative requests past control transfers, memory operations that may fault and illegal instructions.
2. **ID** decodes the instruction and reads registers. It waits on matching EX and MEM destinations, bypasses WB data and ignores writes to x0.
3. **EX** resolves branches, checks alignment and handles integer execution. DOT4 issues after older memory work can advance. EX stays occupied until the response.
4. **MEM** holds request address, strobes and data until a single handshake. Loads select the requested bytes and extend the result.
5. **WB** commits each valid register write once. An older write can finish while a younger memory request waits.

On EBREAK or fault the core drains older work and exposes the stopping PC. While running, the external PC is the fetch address. [The five-stage test](../tb/pipe5_tb.sv) checks accepted fetch addresses independently of architectural writes. It also resets a stalled store and checks dependent DOT4 operations. The conservative interlocks cost cycles on the always-ready workload. EX/MEM forwarding and speculative fetch would need additional hazard and cancellation tests.

## Overlapping DOT4

The previous section describes the default `OVERLAP_DOT4=0`. Set this parameter to 1 on `rv32_pipe5` to use the regular pipeline stages for DOT4. The opcode, signed arithmetic, register file and architectural state stay unchanged.

| Edge | DOT4 destination and data |
| --- | --- |
| ID to EX | Capture the same operands as the ALU, including WB bypass. Track the destination in EX. |
| EX to MEM | Register four signed products. The destination enters MEM. |
| MEM to WB | Select the signed reduction for writeback to the matching register. |

The arithmetic pipeline cannot pause. A DOT4 may therefore enter EX only when an older memory transaction can advance. The core already stops younger fetches for loads and stores in EX. Together these rules keep MEM available for the reduction. Independent DOT4 instructions can issue on successive cycles. A dependent consumer still waits for WB. Reset discards in-flight results and suppresses architectural writes.

[Yosys temporal induction](../scripts/check_overlap.tcl) checks the issue history, pipeline validity, destination register and write enable through WB. Reset is asserted on the first edge. Subsequent instructions, data and handshake inputs are arbitrary. The assertions do not prove numerical correctness, liveness or ISA compliance. [The mixed-stream bench](../tb/overlap_tb.sv) checks arithmetic and retirement order against a software-style register model, including RAW and WAW dependencies, x0, fetch gaps, consecutive issues and mid-burst reset.
