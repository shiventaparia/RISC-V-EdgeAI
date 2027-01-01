# 5-stage RV32 CPU with custom INT8 DOT4: 47% fewer simulated cycles per inference.

```mermaid
flowchart LR
    A[MPU6050] -->|I2C| B[40 samples × 6 axes]
    B --> C[Hardware feature extraction]
    C -->|24 INT8 values| D[5-stage RV32 CPU]
    D <-->|Packed operands and sum| E[4 signed INT8 multipliers]
    D --> F[6 activity scores]
    F --> G[PYNQ-Z2 LEDs]
```

**Both ends of the 47% comparison already use DOT4.** Of the 1,154 cycles saved, register reuse and scheduling account for 658, the faster instruction ROM for about 376 and overlapping DOT4 for 120. The first four rows show the order of the changes.

| Full 24 → 16 → 6 classifier | Mean simulated cycles per inference | Change from previous DOT4 step |
| --- | ---: | ---: |
| Original five-stage DOT4 | 2,445.65 | — |
| Reuse registers and schedule independent instructions | 1,787.65 | −658 |
| Overlap DOT4 execution | 1,667.65 | −120 |
| Read instruction ROM asynchronously **(fast DOT4)** | **1,291.85** | **−375.79** |
| Experimental DOT4 with accumulation | 1,095.85 | −196 |
| RV32I scalar shift-and-add on the same CPU as fast DOT4 | 35,555.85 | Separate baseline |

All runs checked every hidden activation, score and prediction on the same 1,248 BandX windows. Cycles cover reset release through the registered result, excluding acquisition and feature extraction. Fast DOT4 gives a **27.52× speedup** over this software multiply implementation and a **1.89× speedup** over a custom single-lane multiply. [See the programs, counts and comparison limits](docs/architecture-study.md).

## Demo · Hold the I²C clock low during a read

Run this from the repository root with Python 3, NumPy and Icarus Verilog.

```sh
python3 scripts/fault_demo.py --reproduce-bug
```

The first run deliberately reproduces [a real clock-stretch testbench bug](docs/clock-stretch.md). The corrected simulation then holds SCL low mid-burst. Watch the last result (`1001`) change to a fault (`1111`). After the line is released, the controller reconfigures the sensor and accepts 40 fresh samples before showing `1001` again. This uses a simulated MPU6050 and accelerated timing.

[Download v1.0 bitstreams and reports](https://github.com/shiventaparia/RISC-V-EdgeAI/releases/tag/v1.0) · [Wiring and LEDs](docs/live-imu.md) · [12-window self-test](docs/inference.md#board-self-test)

Vivado 2022.2 routed the PYNQ-Z2 images at 100 MHz. **Physical board operation, live accuracy and energy per inference remain unmeasured.**

## What limits performance now?

The fast core averages 255.38 dependency events and 152 loads per inference. Of those dependencies, 98 occur on additions into the running sum. A DOT4 accumulator removes all 98 instructions and their waits, saving another **15.17%** for **87 LUTs and 32 registers** with the same four DSPs. The routed CPU setup slack changed from +0.243 to +0.783 ns at 100 MHz. This experiment stays separate from the standard DOT4 board images.

![Mean simulated classifier latency versus routed CPU area and DSP count](docs/media/area.svg)

The second multiplier saves 764 cycles. The third and fourth together save 382. [Explore the lane trade-off and frequency estimates](docs/architecture-study.md) or [reproduce the original 47% experiment](docs/inference.md).

## Where does the model fail?

The default INT8 classifier gets **976 of 1,248** held-out windows right (78.21%). A model selected using four subject-disjoint validation folds improves upstairs recall from **24/85 to 31/85** and downstairs from **16/91 to 26/91**. It also loses 24 correct walking predictions and overall accuracy falls to 77.40%. Stairs remain difficult. The release includes both models.

The hardware extractor matched all 29,952 expected feature bytes per model on reconstructed inputs. [Original model and data](docs/activity.md) · [Validation and stair confusion matrix](docs/stairs.md) · [Capture new recordings](docs/capture.md) · [Idle-subtracted energy experiment](docs/energy.md)

## Engineering upgrades

The [board self-test](docs/inference.md#board-self-test) used to show success after a single flipped branch bit skipped 11 of 12 windows. The FPGA now checks all 132 output pairs independently of the firmware and flags a hung boot after 32,768 clocks. Run `make profile` to exercise the synthetic diagnostic in RTL and coarse Yosys simulation.

The current live classifier uses **0.5 BRAM tiles**, down from 11 in v1.0, for 445 extra LUTs and 678 additional clocks per window. Both Q48 models routed at 100 MHz with +1.096 ns setup and +0.095 ns hold slack. The linked v1.0 release preserves the earlier implementation.

A [clock-stretch timing sweep](docs/live-imu.md#clock-stretching-at-the-board-clock-ratio) found short SCL pulses that passed the original functional tests. After the fix, the shortest simulated high interval rose from 2.529 to 4.389 µs. Run `make i2c-timing` to compare 502 transactions in RTL and the generic synthesized netlist.

The [post-route check](docs/upgrades.md#checking-asynchronous-inputs-after-routing) caught both a bypassed sensor synchronizer and a hidden hold path in fault-injection tests. See the [build instructions](docs/upgrades.md#verification-and-reproduction) and [board checklist](docs/board-start.txt) for the six current images.

Before programming, run `python3 scripts/pynq_bundle.py --verify build/PYNQ-Z2-Q48.zip` from the matching checkout. The [board checks](docs/upgrades.md#checking-the-board-bundle) caught an older self-test image whose own checksums passed. [Boot simulation](docs/upgrades.md#simulating-a-board-restart) covers PLL startup, BTN0 resets and watchdog failures. Physical PYNQ-Z2 tests are pending.

See the [integration notes](docs/upgrades.md) for the Q48 feature extractor, sensor fault handling, dual-neuron DSP experiment, MMIO SoC, C firmware, formal checks, ASIC workflow and subject-level model analysis.

## Reproduce the checks

Install Python 3 with NumPy, Make, Icarus Verilog, Yosys, Verilator and a C++ compiler. Run `make firmware` separately with the RISC-V bare-metal GCC toolchain for the C interrupt demo. Run `make ci` on Linux or WSL. CI uses synthetic inputs. The recorded-data runs require the [dataset setup](docs/activity.md#reproduce-the-experiment).

The suite includes 38 ALU tests, 1,024 DOT4 comparisons, 4,128 instruction steps, differential tests, protocol checks, formal properties, lint, coverage and nine mutation tests. Full ISA compliance and ASIC implementation remain open. The optional Windows XSim runner encountered a bundled GCC DLL relocation error. Icarus and Verilator supplied the simulation results.

In a Vivado 2022.2 shell run `vivado -mode batch -source scripts/implement.tcl -tclargs dot4` for the four-lane CPU. Use `baseline` for the original core. The original eight-pair scalar and DOT4 microbenchmarks remain in the [architecture notes](docs/architecture.md). See [routed timing](docs/timing.md), [original implementation](docs/implementation.md), [verified baseline source](https://github.com/shiventaparia/RISC-V-EdgeAI/tree/5de7ad66dd9cc5818dcdd645f3ac691095620652) and [single-window replay](docs/pynq.md).

## License and data

Original RTL and software are licensed under [Apache-2.0](LICENSE). BandX-Activity v1.0 by Bidyut Saha and Riya Samanta is licensed under CC BY 4.0. See [attribution and model changes](docs/activity.md#attribution). Raw recordings are excluded from Git.
