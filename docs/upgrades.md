# Integrating the sensor, firmware and verification branches

[PR #14](https://github.com/shiventaparia/RISC-V-EdgeAI/pull/14) preserves the merge commits from [#9](https://github.com/shiventaparia/RISC-V-EdgeAI/pull/9), [#10](https://github.com/shiventaparia/RISC-V-EdgeAI/pull/10) and [#11](https://github.com/shiventaparia/RISC-V-EdgeAI/pull/11), alongside the classifier evaluation and stair studies. The [v1.0 release](https://github.com/shiventaparia/RISC-V-EdgeAI/releases/tag/v1.0) remains the baseline. The results here cover simulation and FPGA implementation. Physical operation is pending.

## PYNQ-Z2 board builds

Vivado 2022.2, xc7z020clg400-1, 100 MHz. The table describes complete PL images. Every routable net was routed, with zero routing errors and zero unconstrained internal endpoints. The external asynchronous interfaces are excluded from synchronous timing. [Hashes and warnings](board-results.json) identify the exact builds. The PL-only ZPS7-1 warning and DSP pipeline recommendations remain in the DRC reports.

| Image | LUTs | FFs | DSPs | BRAM tiles | Setup / hold (ns) | Routed nets |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| v1.0 live reference | 2,119 | 1,341 | 6 | 11 | +0.859 / +0.082 | 3,587 |
| PR #15 sensor reference | 442 | 378 | 3 | 0 | +2.502 / +0.122 | 822 |
| PR #15 Q48 reference, either model | 2,565 | 1,660 | 6 | 0.5 | +0.909 / +0.087 | 4,229 |
| Sensor check | 445 | 379 | 3 | 0 | +2.261 / +0.053 | 827 |
| Original model, Q48 | 2,564 | 1,661 | 6 | 0.5 | +1.096 / +0.095 | 4,224 |
| Stair-weighted model, Q48 | 2,564 | 1,661 | 6 | 0.5 | +1.096 / +0.095 | 4,224 |
| Fast replay | 1,031 | 413 | 4 | 0.5 | +1.187 / +0.050 | 1,621 |
| PR #16 self-test reference | 1,098 | 421 | 4 | 0.5 | +1.175 / +0.098 | 1,660 |
| Hardware-monitored self-test | 1,156 | 486 | 4 | 0.5 | +1.780 / +0.094 | 1,765 |
| Energy experiment | 1,125 | 467 | 4 | 0.5 | +1.408 / +0.072 | 1,756 |

The [late-release fix](live-imu.md#clock-stretching-at-the-board-clock-ratio) adds one flip-flop per sensor design. The sensor diagnostic lost 0.241 ns of setup margin and 0.069 ns of hold margin. The two live routes gained 0.187 ns of setup margin. Placement and routing can change between builds, so these differences describe the specific builds above.

### Checking asynchronous inputs after routing

The constraints exclude BTN0 and the open-drain sensor pins from synchronous input timing. A direct connection from one of these pins into state logic could therefore leave timing green. Before writing a bitstream, [the Vivado check](../scripts/check_board_io.tcl) compares the top-level ports, pin locations, directions and I/O standards with the PYNQ-Z2 assignments. It also checks Pmod drive and slew, the 8 ns reference and the derived 10 ns clock.

In the routed netlist, BTN0 and PLL lock must feed only the first of four startup registers. SCL and SDA must each feed only the first of two sampling registers. The checker traces fanout across hierarchy, requires each stage to be a flip-flop marked `ASYNC_REG` on the core clock and rejects taps before the final stage. Each adjacent pair must have zero intervening logic levels and nonnegative setup **and** hold slack. The hierarchy names are deliberate. Review this check if you rename or retime the chains.

Each `board_io.rpt` records the destination stage and both slacks in ns. The three sensor-capable images each have five links. The other three images each have three. Across all 24 links the lowest setup and hold margins were +8.595 ns and +0.122 ns. These are synchronizer-only margins. The table above gives whole-design timing. See [the per-link results](board-results.json). These internal timing checks do not measure metastability, board-level signal integrity or I²C rise time.

The [Vivado regression](../scripts/test_board_io.tcl) opens the routed sensor checkpoint twice, checking the unmodified design each time. It rejected both injected faults in Vivado 2022.2.

| Change to the in-memory design | Observed rejection |
| --- | --- |
| Disable hold analysis at the second SDA flip-flop | Missing minimum-delay path from SDA stage 0 to stage 1 |
| Connect raw SCL to the second SDA flip-flop | SCL reaches both SCL stage 0 and SDA stage 1 |

### Why the live image changed

The legacy extractor stores 6,144 decision boundaries of 41 bits each. The new extractor stores 24 pairs of Q48 coefficients, 112 bits per pair. A 33-step integer square root handles standard deviation. A 35-step serial multiplier handles normalization. The extractor consumes no block RAM. The system still needs half a tile for classifier memory. Yosys 0.23 counted 252,672 and 3,456 generic memory bits including other arrays, a 98.63% reduction.

The first combined build still copied `cuts.hex` while the new RTL read `params.hex`. The build now checks the number and width of the coefficients and writes to a separate Q48 directory. With the right parameters, the initial 100 MHz route missed setup by 0.161 ns. Vivado reported 23 logic levels from the product sign to the feature register. Initializing the accumulator with the signed bias and accumulating signed partial products removes the final negate and bias add. Neither model required a new feature clock or a change to the sensor rate.

Compared with v1.0, the current live build frees **10.5 BRAM tiles** for **445 additional LUTs and 320 FFs**. The vector is ready in 1,147 clocks, up from 469. The difference is 6.78 µs at the target clock on a nominal two-second window. The original model returns its class in 2,434–2,467 clocks from the final sample edge. The stair model takes 2,429–2,464. These include feature generation and CPU execution.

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
- Verilator 5.006 lint passed for the selected CPU and live hierarchy. The five-stage coverage workload hit 48/52 line and 1,567/1,641 toggle points. All nine mutations were detected, including removal of the early SCL check.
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
vivado -mode batch -source scripts/test_board_io.tcl
python3 scripts/pynq_bundle.py
python3 scripts/pynq_bundle.py --verify build/PYNQ-Z2-Q48.zip
vivado -mode batch -source scripts/probe.tcl -tclargs dual
vivado -mode batch -source scripts/probe.tcl -tclargs soc
```

The `imu` build writes `build/pynq-imu/sensor.dcp` for the two fault injections. The test leaves the saved checkpoint and bitstream unchanged. CI exercises the report parser with synthetic cases. The routed checks require Vivado.

### Checking the board bundle

An old build directory paired the PR #17 instructions with the PR #16 self-test image. The firmware hashes, top module, timing checks and ZIP checksums all passed. The old design used 1,098 LUTs and lacked the 132-comparison monitor in the reviewed 1,156-LUT design. Checking the FPGA configuration against the repository caught the mismatch.

Run `python3 scripts/pynq_bundle.py --verify PATH` from a trusted checkout for the intended revision. Supply the ZIP or a fresh extraction before editing `bench-log.csv`. Python checks 65 file checksums, parses all six bitstreams and report sets, and compares configuration hashes, implementation results and reported ROM hashes to [the reviewed results](board-results.json). No Vivado installation or local builds are needed. Record the printed full-file SHA-256 for each image you use. Verification depends on the checkout and cannot authenticate its origin.

Packaging also compares the actual ROM inputs and checks the order of implementation reports, I/O checks and bitstream generation. It reopens and verifies the staged ZIP before replacing `build/PYNQ-Z2-Q48.zip` and writes `build/board-results.json`. If a deliberate design change fails the comparison, run `python3 scripts/pynq_bundle.py --candidate`. Review `build/board-results.candidate.json` against the prior results, RTL, ROMs and routed reports before updating the reference in a PR. This command leaves the ZIP and reference untouched. See [the board checklist](board-start.txt).

All six designs rebuilt with Vivado 2022.2 from commit `850239f` matched their reviewed configuration bytes, ROM hashes and reported metrics. The full-file hashes changed with the Vivado headers. Both injected I/O faults were rejected on the fresh sensor checkpoint.

Use `bitstream_sha256` to identify the exact file. The separate `configuration_sha256` covers only field `e` of the Vivado bitstream, excluding the metadata header. In [PR #15](https://github.com/shiventaparia/RISC-V-EdgeAI/blob/b7640ccdf13f8c1f28cdd7f5c46e7a435f76dc64/docs/board-results.json), adding I/O checks preserved all six 4,045,564-byte configuration payloads byte for byte. The subsequent clock-stretch fix changed the sensor diagnostic and both live images. The [hardware monitor](inference.md#board-self-test) required a new self-test build only. The other five images retain their exact PR #16 hashes. All ROM input hashes match PR #15.

For a vectorless test run `vivado -mode batch -source scripts/vivado_power.tcl -tclargs build/probe-dual/routed.dcp none build/probe-dual/power.rpt`. The script also accepts SAIF input. The local test used Vivado default switching activity. [Board energy](energy.md) requires a physical measurement.

### Simulating a board restart

After generating the BandX replay and self-test ROMs, run the following with Icarus and a local Vivado 2022.2 installation. Substitute your installation directory or set `XILINX_VIVADO` and omit `--vivado`.

```sh
python3 scripts/check_pynq_boot.py --vivado /mnt/c/Vivado/2022.2
```

The [testbench](../tb/pynq_boot_tb.sv) drives the 125 MHz input and BTN0 on `pynq_z2` using Xilinx PLL and buffer models. It checks the 10 ns core period, reset at lock, four-stage button response and stable LED outputs. Each run resets after completion, interrupts another boot and checks the result again. Counts start after reset release.

| BandX case | LD3 through LD0 | Simulated clocks |
|---|---|---:|
| Fast replay | `1000` | 1,287 |
| All 132 self-test comparisons | `1110` | 17,687 |
| Exit after one record | `1111` | 1,480 |
| Watchdog on infinite loop | `1111` | 32,768 |

The script edits temporary ROM copies for the two firmware faults. With BTN0 disconnected, the bench must fail specifically at reset assertion. These are functional RTL simulations. They do not measure routed delays, physical lock time, button bounce or operation on a board.

## ASIC development workflow

The [manual workflow](../.github/workflows/asic-chipflow.yml) follows the [pinned chipflow IHP example](https://github.com/noslacklabs/tapeout-automation/blob/dc25931050432543ca2094a08e32d20db60f7f99/projects/counter-ihp/chip.toml). Run `make asic-test` to stage the canonical DOT4 RTL, single-instance bench and IHP SG13G2 configuration under `build/asic`. With that chipflow revision installed, run `chipflow validate build/asic/chip.toml --structure-only`.

Local schema validation and all six standalone RTL checks passed. The 520 µm square floorplan, 10 ns clock and external timing budgets are initial assumptions. The Docker/LibreLane physical flow, GDSII, DRC, LVS, extracted timing and SDF simulation remain unverified. The workflow propagates failures and retains the available reports.

## Model stability

Rerunning `python3 scripts/eval_ml_rigor.py` reproduced [the recorded metrics](ml-rigor.json). The original split used participants 1–26 for fitting and 27–33 for testing. Seeds 6050–6052 yielded mean INT8 accuracy of 77.91% with a 0.26 percentage point standard deviation. Subject 27 scored 452/453, subject 28 scored 14/56 and subject 32 scored 106/200.

Five subject-disjoint folds over all 33 people gave 88.97% ± 2.66 percentage points and macro F1 of 0.7131 ± 0.0414. This is a separate exploratory split. The original held-out accuracy stays 78.21%. At a post-hoc logit margin of 2,000, coverage falls to 79.3% and selective accuracy reaches 86.9%. This threshold is not enabled on the board. The [metrics ledger](metrics.json) checks selected values and [the generator](../scripts/gen_visuals.py) renders the figures.

## Pre-board hardening (integration/preboard-hardening)

All Antigravity commits (PRs #8–#11) and Codex commits (PRs #12–#18, including `v1.0` at `c162884`, `850239f` and `5299e0d`) are verified ancestors of `origin/main` (`3f3952c`). All historical numbers above remain preserved.

### Initial START setup time after late SCL release

In the PR #18 `rtl/imu_i2c.sv`, `FREE` pulled `sda_low` immediately after seeing `scl == 1` on a quarter tick. If `SCL` rose just before that tick (e.g., power-up pull-up or lingering stretch), initial `START` setup `t_SU;STA` dropped to tens of nanoseconds, below the 4.7 µs Standard-mode (100 kHz) minimum.

- Added `FREE_GUARD` and `FREE_SETUP` (fits inside the existing 5-bit `state` register: **0 extra FFs**), requiring two full high quarters before pulling `SDA` low for `START` or starting bus-clear clocks.
- Added defensive `!scl` re-entry guards in `RE_GUARD` and `RE_START`, and formal assertions in `imu_i2c.sv` verifying `FREE`/`FREE_GUARD`/`FREE_SETUP` keep both lines released.
- Extended `tb/imu_i2c_timing_tb.sv` to sweep all 250 late-release phases before initial `START` (`t_SU;STA >= 4.7 µs`, `t_HD;STA >= 4.0 µs`). Both RTL and the Yosys-synthesized netlist matched byte-for-byte: `data=4389 clear=4389 STOP=4389 t_SU_STA=5024 t_HD_STA=5000 violations=0`.
- Added 10th mutation test (`i2c_free_early_start`) in `scripts/mutate_check.py`: **10/10 mutants killed**.

### All-six board-wrapper simulation

`scripts/check_pynq_boot.py` previously simulated only `pynq_z2` (`fast` and `selftest`). Added `tb/pynq_sensor_boot_tb.sv` (`pynq_imu_check` and `pynq_live`) and `tb/pynq_energy_boot_tb.sv` (`pynq_energy`), plus 1-clock synchronizer-latency verification. All six wrappers passed against installed Vivado 2022.2 `PLLE2_BASE`/`BUFG` models:

- `fast` (`1000`, `1,287` clocks, open `BTN0` rejected), `selftest` (`1110`, `17,687` clocks; short `1,480` and hang `32,768` → `1111`)
- `energy` (`T11` active = `5,156` clocks for shortened `BATCH=4`, `BTN0` resets `led` and `active`)
- `sensor` (`pynq_imu_check`, mid-config `BTN0` reset release, stationary `001` → rotating `010`)
- `live` / `stairs` (`pynq_live`, mid-config `BTN0` reset release, 40 BandX samples over I²C → Q48 `params.hex` → `LED=1010`)

Note: generating `live`/`stairs` hex files on Windows Python produces CRLF, which fails the LF SHA-256 preflight check; generate them in WSL (`python3 scripts/live_imu.py bandx && python3 scripts/live_imu.py stairs`).

### Vivado 2022.2 rebuild comparison against PR #18

| Image | Config vs PR #18 | LUTs (was) | FFs (was) | Setup ns (was) | Hold ns (was) | Nets |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| `sensor` | updated (`imu_i2c.sv`) | 447 (445) | 379 (379) | +2.342 (+2.261) | +0.122 (+0.053) | 823 |
| `live` | updated (`imu_i2c.sv`) | 2,585 (2,564) | 1,661 (1,661) | +0.739 (+1.096) | +0.059 (+0.095) | 4,241 |
| `stairs` | updated (`imu_i2c.sv`) | 2,585 (2,564) | 1,661 (1,661) | +0.739 (+1.096) | +0.059 (+0.095) | 4,241 |
| `fast` | **byte-identical** | 1,031 (1,031) | 413 (413) | +1.187 (+1.187) | +0.050 (+0.050) | 1,621 |
| `selftest` | **byte-identical** | 1,156 (1,156) | 486 (486) | +1.780 (+1.780) | +0.094 (+0.094) | 1,765 |
| `energy` | **byte-identical** | 1,125 (1,125) | 467 (467) | +1.408 (+1.408) | +0.072 (+0.072) | 1,756 |

All six routes completed with zero routing errors, zero unconstrained internal endpoints, and zero critical warnings. `scripts/test_board_io.tcl` rejected both injected faults on the fresh `sensor.dcp`. `docs/board-results.json` on this branch reflects the rebuilt sensor images; PR #18's exact baseline remains in the table above and on `main`.

![INT8 confusion matrix](images/confusion-matrix.svg)
![Accuracy by held-out subject](images/subject-accuracy.svg)
![Quantization and smoothing comparison](images/quantization-ablation.svg)
