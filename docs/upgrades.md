# Engineering Upgrades Summary

This page documents the verification, hardware efficiency, SoC/toolchain, ASIC workflow, and ML-rigor upgrades added in stacked PRs #8–#11. All existing Vivado reports on `main` are preserved as pre-change baselines until Vivado is re-run.

## 1. Zero-BRAM Feature Quantizer (`imu_features.sv`)

The legacy `cuts` lookup table stored `24 × 256 × 41` bits (`251,904` ROM bits, ~10.5 BRAM tiles on Zynq-7020) to quantize 24 features once every ~2 seconds. Setting `USE_CUT_ROM=0` (new default) replaces it with 24 Q48 `(alpha, beta)` fixed-point pairs (`2,688` bits), a bit-serial 35-cycle signed multiply, and a 33-cycle restoring 66-bit integer `isqrt` for population standard deviation — **zero BRAMs, zero extra DSPs**.

- Yosys memory bits: **252,672 → 3,456 bits (-98.6%)**
- BandX verification: **29,952 / 29,952 bytes** matched NumPy bit-for-bit at **1,147 clocks** (`11.47 µs`, `<0.0006%` of a 2 s window)
- `delta_q` is pre-registered during `LATCH` (zero extra cycles) to break the legacy `axis_reg → changes_reg` critical path reported in [live-reports.txt](live-reports.txt).

![imu_features memory-bit reduction](images/memory-reduction.svg)

## 2. Verification, Formal Proofs & Mutation Testing

| Check | Result |
| --- | --- |
| Golden RV32I + `DOT4` ISS differential co-sim (`tb/diff_tb.sv`) | Passed on `rv32_core`, `rv32_pipe5(OVERLAP_DOT4=0)`, `rv32_pipe5(OVERLAP_DOT4=1)` (compliance unstalled/stalled + 612-step randomized memory/branch/DOT4 suite) |
| Valid/ready bus-protocol assertions | Enforced in both `tb/diff_tb.sv` and `tb/verilator_pipe5.cpp` |
| Formal `dot4_pipe` equivalence (`scripts/check_dot4_equiv.tcl`) | Compositional Yosys SAT proof passed for `USE_DSP=0` and `USE_DSP=1` |
| Formal WP486 packing (`scripts/check_dot4_dual.tcl`) | Borrow-correction identity proved across all reachable signed 8×8 product pairs |
| Verilator `-Wall` lint (`scripts/verilator.vlt`) | Zero warnings across all `rtl/` files (no `WIDTH` or `UNUSEDSIGNAL` waivers in `rtl/`) |
| Verilator coverage on `rv32_pipe5` | **46/47 line (97.9%)**, **1,531/1,604 toggle (95.4%)** |
| Mutation suite (`scripts/mutate_check.py`) | **8/8 killed (100%)** |
| RVFI wrapper (`tb/rvfi_rv32_pipe5.sv`, `formal/rv32_pipe5.sby`) | Ready for SymbiYosys / `riscv-formal` |

![rv32_pipe5 overlapping DOT4 pipeline timing](images/dot4-overlap-wave.svg)

![imu_i2c recovery and repeated-START timing](images/i2c-recovery-wave.svg)

## 3. Sensor Hardening, Fault Latching & Unified Schema

- `rtl/mpu6050.sv`: added `STUCK_LIMIT` (default 16 identical readings), configurable `STALE_LIMIT` (transient-glitch debounce), and `saturated` rail-clipping flag (`tb/mpu_hardening_tb.sv`).
- `fpga/live_classifier.sv` / `fpga/live_system.sv`: separated sensor `window_clear` from `reset` so a subsequent sensor error can no longer silently clear a latched CPU fault.
- `config/sensor_schema.json` + `scripts/check_sensor_schema.py`: CI-checked single source of truth across `mpu6050.sv`, `edgeai_imu.ino`, `capture_imu.py`, `live_imu.py`, and `train_har.py` (explicitly documenting the `±250` vs `±500 °/s` gyro difference).

## 4. WP486 Dual-Neuron DSP, MMIO Mini-SoC & C Toolchain

- `rtl/dot4_dual_dsp.sv`: computes `dot4(x, wa)` and `dot4(x, wb)` simultaneously in **4 multipliers instead of 8** using AMD WP486 packing (`tb/dot4_dual_tb.sv`: 4,100/4,100 passed).
- `rtl/rv32_soc_cpu.sv`: adds `Zicntr` (`mcycle`/`minstret`), project counters (`0xcc0..0xcc5`), and minimal M-mode external IRQ / `MRET`.
- `fpga/edgeai_soc.sv` + `rtl/uart_tx.sv`: clean MMIO map (ROM, SRAM, LEDs, 8N1 UART TX, IMU window status/IRQ ack, 6 read-only feature registers). `tb/soc_tb.sv` verified **2 consecutive windows with zero CPU reset**, UART `'15'`, `mcycle=247`, `minstret=113`.
- `fw/`: freestanding C firmware (`crt0.S`, `link.ld`, `har.c` with `.insn r 0x0b, 0, 0, ...` inline asm, `Makefile`), built and simulated in the `c-firmware` GitHub Actions job.

## 5. ASIC Workflow (`chipflow`) & Vivado Scripts

- `asic/chip.toml` + `.github/workflows/asic-chipflow.yml`: manual `workflow_dispatch` GitHub Actions job running `noslacklabs/tapeout-automation` (`chipflow`, LibreLane / IHP SG13G2) on `dot4_pipe` for GDSII, DRC/LVS, OpenSTA corners, and SDF post-route simulation.
- `scripts/implement.tcl`: added optional `FMAX_SWEEP=1` binary-search post-route Fmax estimator.
- `scripts/vivado_power.tcl`: SAIF/VCD-annotated simulation-based `report_power` script.
- Note: **Vivado was not installed in this environment**, so updated Xilinx post-route LUT/BRAM/DSP/Fmax/power numbers still require running Vivado locally.

## 6. ML Rigor & Uncertainty Analysis (`scripts/eval_ml_rigor.py`)

Measured on `BandX-Activity v1.0` (raw ZIP stays outside Git):

- **Multi-seed PTQ (seeds 6050–6052, subjects 27–33):** `77.91% ± 0.26%`
- **5-fold GroupKFold across all 33 subjects:** **`88.97% ± 2.66%` accuracy**, **`0.7131 ± 0.0414` macro F1** (subjects 27–33 are a harder-than-average split)
- **Clipping rate:** `0.00%` weights, `0.93%` inputs
- **Per-subject extremes (held-out):** S27 `452/453` (`99.8%`) vs S28 `14/56` (`25.0%`) and S32 `106/200` (`53.0%`)
- **Logit-margin abstention:** `margin ≥ 2000` retains **79.3%** of windows while raising selective accuracy from **78.2% → 86.9%**
- Full machine-readable data: [ml-rigor.json](ml-rigor.json) and [metrics.json](metrics.json) (drift-checked in CI by `scripts/check_metrics.py`).

![INT8 confusion matrix](images/confusion-matrix.svg)

![Per-subject held-out accuracy](images/subject-accuracy.svg)

![Quantization and smoothing ablation](images/quantization-ablation.svg)
