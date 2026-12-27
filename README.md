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
python3 scripts/gen_trace.py
iverilog -g2012 -s trace_tb -o build/trace rtl/*.sv tb/trace_tb.sv
vvp build/trace
iverilog -g2012 -s bus_tb -o build/bus rtl/*.sv tb/bus_tb.sv
vvp build/bus
```

The Python generator supplies 4,128 deterministic instruction steps with expected PC, destination and value. The trace bench checks execution and register updates. It supplies instructions directly, so a separate program bench exercises real PC-indexed fetches, packed arithmetic, loads and stores. The bus bench holds requests pending and resets during a store. These are targeted regressions. Full architectural compliance remains open.

The [architecture notes](docs/architecture.md) explain the 792 vs 60 cycle microbenchmark. Both implementations return 65,532 on eight synthetic input pairs.

## Reproduce the FPGA reports

From a Vivado 2022.2 command shell at the repository root, run

```sh
vivado -mode batch -source scripts/implement.tcl
```

The script writes reports under build/impl. It routes once with a 10 ns target, then applies a 20 ns clock to the same routing. Its exit check covers fallback setup and hold. Inspect both timing reports and the route and DRC summaries before drawing conclusions. See [measured results](docs/implementation.md).

The optional Windows XSim runner targets the ALU and core benches. Local elaboration stopped when Windows rejected Vivado's bundled MinGW GCC with an illegal system DLL relocation. Simulations were run with Icarus in CI.

## Next experiment

Register the DOT4 products and measure both the extra execution cycles and the change in critical path delay. Integration with the Zynq processing system, board tests and a trained activity classifier remain open.
