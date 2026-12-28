# RISC-V-EdgeAI

A SystemVerilog RV32I-based CPU with a signed four-lane INT8 dot product. The PYNQ-Z2 design reads an MPU6050, extracts 24 INT8 features from each 40-sample window and runs a six-activity classifier on a five-stage CPU. Both the live design and an independent sensor diagnostic have routed 100 MHz bitstreams. Physical operation and live accuracy remain unverified.

Start with the [wiring, LED guide and validation results](docs/live-imu.md). For the zero-BRAM quantizer, differential/formal/coverage/mutation suite, WP486 dual-neuron DSP, MMIO SoC, C toolchain, `chipflow` ASIC workflow, ML rigor plots and waveforms, see [engineering upgrades](docs/upgrades.md). The hardware extractor reproduced every feature byte on 1,248 windows reconstructed from the recorded dataset. Sensor sampling and board operation still need hardware checks.

The [inference experiment](docs/inference.md) reduces mean classifier latency from 2,445.65 to 1,291.85 simulated cycles over 1,248 windows. It combines register reuse, overlapping DOT4 execution and a faster instruction ROM. The [board self-test](docs/inference.md#board-self-test) checks twelve windows against the integer reference in firmware.

## What was measured

| CPU | Scalar cycles | DOT4 cycles | DOT4 cycles with always-ready memory |
| --- | ---: | ---: | ---: |
| Original fetch/execute core | 792 | 60 | 36 |
| Fetch/execute with pipelined DOT4 | 792 | 60 | 40 |
| Five-stage, blocking DOT4 | 726 | 55 | 47 |
| Five-stage, overlapping DOT4 | 726 | 54 | 43 |

The first two counts include periodic memory stalls. Every run uses eight synthetic byte pairs and produces 65,532. These are simulator cycle counts for a data-dependent microbenchmark. They do not measure classifier latency. See [architecture and counters](docs/architecture.md) and [routed timing](docs/timing.md).

The INT8 model classified 976 of 1,248 held-out windows correctly. The five-stage RTL matched its integer reference on all 1,248, including the incorrectly classified windows. See the [subject split, confusion matrix and firmware](docs/activity.md). The [PYNQ-Z2 demo](docs/pynq.md) replays one of these windows.

## Reproduce the tests

With Python 3, NumPy, Icarus Verilog and Yosys, run the same tests as CI.

```sh
python3 scripts/regress.py
python3 scripts/profile_har.py fixture
python3 scripts/live_imu.py fixture --simulate
yosys -c scripts/check_overlap.tcl
yosys -c scripts/check_i2c.tcl
yosys -q scripts/portable.ys
```

The Python generator supplies 4,128 deterministic instruction steps with expected PC, destination and value. The trace bench checks execution and register updates. It supplies instructions directly, so a separate program bench exercises real PC-indexed fetches, packed arithmetic, loads and stores. The bus bench holds requests pending and resets during a store. These are targeted regressions. Full architectural compliance remains open.

CI also checks signed extremes, dependent DOT4 operations, cancellation on reset, counter reads, firmware with synthetic weights and the replay memory interface. To run the recorded-data regression locally follow [these instructions](docs/activity.md). No raw data or generated images are tracked.

## Reproduce the FPGA reports

From a Vivado 2022.2 command shell at the repository root, run

```sh
vivado -mode batch -source scripts/implement.tcl -tclargs pipe5
```

Choose `baseline`, `lut`, `dsp`, `perf`, `pipe5` or `overlap`. Reports go under `build/impl` for baseline or `build/impl-<mode>` otherwise. Each run checks DSP count and rechecks the same routing at 50 MHz. All new modes require nonnegative setup and hold slack at 100 MHz. The [original baseline report](docs/implementation.md) and [verified source tree](https://github.com/shiventaparia/RISC-V-EdgeAI/tree/5de7ad66dd9cc5818dcdd645f3ac691095620652) remain available.

The optional Windows XSim runner targets the ALU and core benches. Local elaboration stopped when Windows rejected Vivado's bundled MinGW GCC with an illegal system DLL relocation. Simulations were run with Icarus in CI.

## Remaining engineering work

Verify the replay, sensor and live images on a physical board. The [ESP32 capture tools](docs/capture.md) support collecting new labeled recordings for calibration. Confirm sensor orientation, offsets and sampling on hardware. Improve stair recognition using validation participants separate from the held-out test group. The portable Yosys check targets generic logic. ASIC cell mapping, SRAM selection, constraints, floorplanning, routing and signoff remain future work.
