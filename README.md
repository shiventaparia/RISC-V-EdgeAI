# RISC-V-EdgeAI

A from-scratch educational RV32I-based soft processor with a planned INT8 inference accelerator for PYNQ-Z2.

This is an incremental engineering project, not yet a working CPU or FPGA bitstream. The first milestone isolates the execution datapath so it can be checked before adding state and instruction decoding.

## Milestones

| Milestone | Scope | Status |
| --- | --- | --- |
| M0 | RV32I integer ALU + directed verification | In review |
| M1 | Register file, decoder, immediate generator | Planned |
| M2 | Baseline RV32I instruction execution and memory | Planned |
| M3 | Five-stage pipeline, forwarding, stalls and flushes | Planned |
| M4 | INT8 dot-product/MAC acceleration and integration | Planned |
| M5 | PYNQ-Z2 implementation, timing, resource and latency results | Planned |

The initial baseline is deliberately non-pipelined. A validated reference execution path will make pipeline regressions easier to diagnose. Accelerator interface, model and lane count will be decided later using measurements.

## Run the ALU test

For Windows with Vivado 2022.2:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_xsim.ps1
```

If installed elsewhere, pass `-VivadoBin "C:\path\to\Vivado\bin"`.

For Icarus Verilog (Linux/compatible environment):

```sh
mkdir -p build
iverilog -g2012 -s rv32_alu_tb -o build/alu_sim rtl/rv32_alu.sv tb/rv32_alu_tb.sv
vvp build/alu_sim
```

A simulation result is not an FPGA implementation or ISA compliance result. The ALU is only the first block.

## References

- [RISC-V Unprivileged ISA: RV32I](https://docs.riscv.org/reference/isa/unpriv/rv32)
- [PYNQ-Z2 documentation](https://pynq.readthedocs.io/en/latest/)

See [design notes](docs/architecture.md) for the interface and open decisions.
