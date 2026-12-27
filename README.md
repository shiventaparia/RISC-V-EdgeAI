# RISC-V-EdgeAI

A small RV32I-based processor for exploring signed INT8 activity recognition on PYNQ-Z2. The current prototype runs machine code in simulation. The first acceleration experiment is a four-lane signed dot product.

## Reproduce the tests

With Icarus Verilog in a POSIX shell, run

```sh
mkdir -p build
iverilog -g2012 -s rv32_alu_tb -o build/alu rtl/rv32_alu.sv tb/rv32_alu_tb.sv
vvp build/alu
iverilog -g2012 -s core_tb -o build/core rtl/*.sv tb/core_tb.sv
vvp build/core
```

The Windows XSim script covers only the ALU. Its launcher remains unverified locally.

The core test uses synthetic operands, instruction and data wait states, and a bounded timeout. It writes a result of 65532 to byte address 16. See [architecture and review exercise](docs/architecture.md).

## Remaining work

Extend the scalar comparison to a full classifier, validate more instructions against an independent ISA model, synthesize for PYNQ-Z2, and measure timing and utilization. Pipeline changes will follow the baseline measurements. Training and deploying a classifier require labeled data. No FPGA results, ISA compliance or inference speedup are claimed.
