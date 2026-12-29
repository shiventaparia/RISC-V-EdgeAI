# Integrating the sensor, firmware and verification branches

[PR #14](https://github.com/shiventaparia/RISC-V-EdgeAI/pull/14) preserves the merge commits from [#9](https://github.com/shiventaparia/RISC-V-EdgeAI/pull/9), [#10](https://github.com/shiventaparia/RISC-V-EdgeAI/pull/10) and [#11](https://github.com/shiventaparia/RISC-V-EdgeAI/pull/11), alongside the classifier evaluation and stair studies. The [v1.0 release](https://github.com/shiventaparia/RISC-V-EdgeAI/releases/tag/v1.0) remains the baseline. The results here cover simulation and FPGA implementation. Physical operation is pending.

## PYNQ-Z2 board builds

Vivado 2022.2, xc7z020clg400-1, 100 MHz. The table describes complete PL images. Every routable net was routed, with zero routing errors and zero unconstrained internal endpoints. The external asynchronous interfaces are excluded from synchronous timing. [Hashes and warnings](board-results.json) identify the exact builds. The PL-only ZPS7-1 warning and DSP pipeline recommendations remain in the DRC reports.

| Image | LUTs | FFs | DSPs | BRAM tiles | Setup / hold (ns) | Routed nets |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| v1.0 live reference | 2,119 | 1,341 | 6 | 11 | +0.859 / +0.082 | 3,587 |
| Sensor check | 442 | 378 | 3 | 0 | +2.502 / +0.122 | 822 |
| Original model, Q48 | 2,565 | 1,660 | 6 | 0.5 | +0.909 / +0.087 | 4,229 |
| Stair-weighted model, Q48 | 2,565 | 1,660 | 6 | 0.5 | +0.909 / +0.087 | 4,229 |
| Fast replay | 1,031 | 413 | 4 | 0.5 | +1.187 / +0.050 | 1,621 |
| Firmware self-test | 1,098 | 421 | 4 | 0.5 | +1.175 / +0.098 | 1,660 |
| Energy experiment | 1,125 | 467 | 4 | 0.5 | +1.408 / +0.072 | 1,756 |

### Why the live image changed

The legacy extractor stores 6,144 decision boundaries of 41 bits each. The new extractor stores 24 pairs of Q48 coefficients, 112 bits per pair. A 33-step integer square root handles standard deviation. A 35-step serial multiplier handles normalization. The extractor consumes no block RAM. The system still needs half a tile for classifier memory. Yosys 0.23 counted 252,672 and 3,456 generic memory bits including other arrays, a 98.63% reduction.

The first combined build still copied `cuts.hex` while the new RTL read `params.hex`. The build now checks the number and width of the coefficients and writes to a separate Q48 directory. With the right parameters, the initial 100 MHz route missed setup by 0.161 ns. Vivado reported 23 logic levels from the product sign to the feature register. Initializing the accumulator with the signed bias and accumulating signed partial products removes the final negate and bias add. Neither model required a new feature clock or a change to the sensor rate.

Compared with v1.0, the change frees **10.5 BRAM tiles** for **446 additional LUTs and 319 FFs**. The vector is ready in 1,147 clocks, up from 469. The difference is 6.78 µs at the target clock on a nominal two-second window. The original model returns its class in 2,434–2,467 clocks from the final sample edge. The stair model takes 2,429–2,464. These include feature generation and CPU execution.

Icarus checked 29,952 bytes in each extractor mode for each model. The Q48 live CPU also reproduced every hidden byte, score and prediction on 1,248 reconstructed windows per model. See [the sensor protocol](live-imu.md) and [the stair trade-off](stairs.md).

![Generic memory bits before and after replacing the lookup table](images/memory-reduction.svg)

## Sensor faults

The [sensor schema](../config/sensor_schema.json) and its CI check cover settings across the RTL, ESP32 sketch, capture script and training pipeline. The FPGA uses ±250 °/s. The ESP32 sketch uses ±500 °/s. Calibration and orientation on the actual board still need checking.

Simulation exercised 16 identical samples, optional tolerance for stale readings, clipping at the signed limits, readback failures, clock stretching, timeout and recovery. A sensor error clears a partial window while a processor fault stays latched until reset. The nominal timing run verified the 5,000,000-clock poll interval. The [fault demo](clock-stretch.md) contains an actual simulated trace. These two diagrams illustrate the protocols.

![Illustration of overlapping DOT4 issue](images/dot4-overlap-wave.svg)
![Illustration of I²C recovery and repeated START](images/i2c-recovery-wave.svg)

## Standalone experiments

These are CPU or module builds without board pins. Vivado used a 10 ns clock and 2 ns input and output budgets. Routing beyond the module boundary and clock distribution are incomplete in this mode. The standalone SoC and dual multiplier are separate experiments. The six board images use standard DOT4 wherever a CPU is present.

| Out-of-context module | LUTs | FFs | DSPs | BRAM tiles | Setup / hold (ns) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Five-stage DOT4 | 969 | 411 | 4 | 0 | +0.243 / +0.117 |
| Five-stage DOT4ACC | 1,056 | 443 | 4 | 0 | +0.783 / +0.108 |
| Dual-neuron multiplier | 135 | 194 | 4 | 0 | +0.321 / +0.397 |
| MMIO SoC, C firmware | 1,672 | 764 | 4 | 1 | +0.118 / +0.144 |

- **Five-stage core.** The optional fixed-route frequency sweep estimated 102.49 MHz for DOT4 and 108.50 MHz for DOT4ACC. See [the classifier comparison](architecture-study.md) for measurement boundaries.
- **Dual multiplier.** Four shared signed activations are multiplied by two sets of weights. The low product sign corrects a borrow into the high product. The first route used six DSPs because Vivado also mapped two pair additions to DSPs. Directing the reductions into fabric retained all four packed products with four DSPs. Icarus checked 4,100 dual results. Verilator checked both outputs for 16,777,216 input vectors, permuting the byte triples so every lane exercises each triple. Yosys separately proved the borrow identity for in-range products. The simulation does not enumerate all possible 96-bit vectors.
- **SoC.** The separate multicycle core has 32-bit cycle and retirement counters, project counters, external IRQ and MRET support. It uses a 4 KiB instruction ROM, 4 KiB SRAM and MMIO for LEDs, UART, interrupt status and six feature words. The first route missed by 1.305 ns. Registering operands at fetch and separating the SRAM read from the MMIO mux brought the miss to 0.154 ns while inferring one RAMB36. A post-route physical optimization pass closed the remaining path without relaxing constraints.

### Two windows and one lost interrupt

The test firmware computes a small synthetic sum using two DOT4 instructions per window. It exercises interrupts and the data path independently of model accuracy. In the original SoC a new window arriving exactly when software acknowledged the old one could lose its interrupt. The negative control timed out after the first UART character. The replacement window now takes priority. The producer must still avoid overwriting an unacknowledged window earlier in the handler. There is no input queue.

Both the generated assembly and compiled C ran two windows without another reset. An independent UART decoder received `15` in normal and simultaneous-acknowledge runs. The normal paths recorded 247 cycles / 113 instructions for assembly and 427 / 165 for the local GCC 12.2 build. These counters include waiting for testbench stimulus.

## Verification and reproduction

Run `make ci` and `make firmware` with the [tools described in the README](../README.md). The latter uses `riscv64-unknown-elf-gcc`. The SoC tests have distinct ROM directories. Local verification included the following checks.

- Differential tests compared the baseline and both five-stage schedules with a golden instruction simulator on a directed suite and 612-step randomized stream. Bus assertions checked stalls and writes.
- Verilator 5.006 lint passed for the selected CPU and live hierarchy. The five-stage coverage workload hit 48/52 line and 1,567/1,641 toggle points. All eight mutations were detected.
- Yosys checked DOT4 control alignment, reduction equivalence, packing extraction and I²C progress. [The RVFI subset](../scripts/check_rvfi.tcl) checks reset, writeback suppression and retirement order by induction. Full ISA compliance remains open.

For the board builds first generate [the original and weighted model inputs](stairs.md#reproduce) and [the replay and self-test images](inference.md#reproduce). Run the following from the root in an environment with Vivado available.

```sh
python3 scripts/live_imu.py bandx --nominal
python3 scripts/live_imu.py stairs --simulate
for mode in imu live fast selftest energy
do
  vivado -mode batch -source scripts/build_pynq.tcl -tclargs bandx "$mode"
done
vivado -mode batch -source scripts/build_pynq.tcl -tclargs stairs live
python3 scripts/pynq_bundle.py
vivado -mode batch -source scripts/probe.tcl -tclargs dual
vivado -mode batch -source scripts/probe.tcl -tclargs soc
```

The bundle checks timing, routing, pin assignments, DRC severity, clocks and memory inputs. It writes `build/PYNQ-Z2-Q48.zip` and `build/board-results.json`. See [the board checklist](board-start.txt). New builds can differ in bitstream timestamps and hashes.

For a vectorless test run `vivado -mode batch -source scripts/vivado_power.tcl -tclargs build/probe-dual/routed.dcp none build/probe-dual/power.rpt`. The script also accepts SAIF input. The local test used Vivado default switching activity. [Board energy](energy.md) requires a physical measurement.

## ASIC development workflow

The [manual workflow](../.github/workflows/asic-chipflow.yml) follows the [pinned chipflow IHP example](https://github.com/noslacklabs/tapeout-automation/blob/dc25931050432543ca2094a08e32d20db60f7f99/projects/counter-ihp/chip.toml). Run `make asic-test` to stage the canonical DOT4 RTL, single-instance bench and IHP SG13G2 configuration under `build/asic`. With that chipflow revision installed, run `chipflow validate build/asic/chip.toml --structure-only`.

Local schema validation and all six standalone RTL checks passed. The 520 µm square floorplan, 10 ns clock and external timing budgets are initial assumptions. The Docker/LibreLane physical flow, GDSII, DRC, LVS, extracted timing and SDF simulation remain unverified. The workflow propagates failures and retains the available reports.

## Model stability

Rerunning `python3 scripts/eval_ml_rigor.py` reproduced [the recorded metrics](ml-rigor.json). The original split used participants 1–26 for fitting and 27–33 for testing. Seeds 6050–6052 yielded mean INT8 accuracy of 77.91% with a 0.26 percentage point standard deviation. Subject 27 scored 452/453, subject 28 scored 14/56 and subject 32 scored 106/200.

Five subject-disjoint folds over all 33 people gave 88.97% ± 2.66 percentage points and macro F1 of 0.7131 ± 0.0414. This is a separate exploratory split. The original held-out accuracy stays 78.21%. At a post-hoc logit margin of 2,000, coverage falls to 79.3% and selective accuracy reaches 86.9%. This threshold is not enabled on the board. The [metrics ledger](metrics.json) checks selected values and [the generator](../scripts/gen_visuals.py) renders the figures.

![INT8 confusion matrix](images/confusion-matrix.svg)
![Accuracy by held-out subject](images/subject-accuracy.svg)
![Quantization and smoothing comparison](images/quantization-ablation.svg)
