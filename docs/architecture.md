# Architecture notes

## Decisions so far

- Project: RISC-V-EdgeAI.
- Target board: PYNQ-Z2, confirmed available by Shiven.
- Start with individual simulated RTL blocks, then build a baseline core, pipeline it and add an accelerator.
- Implement original RTL, with the RISC-V ISA specification as the behavioural reference.
- Keep the repository private until the first working milestone is reviewed.

The CPU is intended to be synthesized in programmable logic; the PYNQ host/processing system can eventually load programs and report results. This is a proposed partition, not yet implemented.

## Proposed datapath

```text
instruction memory -> fetch / PC -> decode / immediate
                                      |       |
                                      v       v
                                  register file
                                      |
                             ALU / branch logic
                                      |
                                  load/store
                                      |
                                   writeback
```

Future accelerator: signed INT8 multiplication, 32-bit accumulation and a measurable software-vs-hardware inference benchmark. Memory-mapped command/status is one candidate; a custom instruction is another. Neither is committed yet.

## M0 ALU interface

- `a, b`: two 32-bit operands.
- `op`: internal four-bit selector, loosely matching {funct7[5], funct3} for RV32I R-type arithmetic. This is not an instruction decoder.
- `result`: 32-bit output; addition/subtraction wrap modulo 2^32.
- `valid`: asserted for a supported selector, otherwise zero.

| op | Operation |
| --- | --- |
| 0 | ADD |
| 1 | SLL |
| 2 | SLT (signed) |
| 3 | SLTU |
| 4 | XOR |
| 5 | SRL |
| 6 | OR |
| 7 | AND |
| 8 | SUB |
| D | SRA |

Shift amounts use only the bottom five bits of b. Unsupported selectors return zero and deassert valid. No flags, multiplier, division, state, memory access or branch decisions are implemented here.

## Next contributor checkpoint

Before adding the register file, decide whether it should have asynchronous read ports and synchronous writes, or explicitly registered reads. Discuss the implications for a first baseline core and a later pipeline. Implement or review a small register-file testbench that exercises x0, reset assumptions, and writes/readback.

Record real decisions and results as we make them; do not add fabricated benchmarks or board claims.
