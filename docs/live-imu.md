# Live MPU6050 on the PYNQ-Z2

Two independent PL images use the same sensor controller. The first helps check the sensor without the classifier. The second performs acquisition, feature extraction and repeated RV32 inference. Vivado routed both designs. RTL tests drive the internal clock directly, bypassing the physical PLL. **No physical board or live sensor measurement has been made.**

The [v1.0 release](https://github.com/shiventaparia/RISC-V-EdgeAI/releases/tag/v1.0) uses the original table-based extractor. The integrated build uses Q48 arithmetic and adds stuck-sample detection. See [board results and hashes](board-results.json) before comparing builds.

## First board session

Use one MPU6050 breakout compatible with **3.3 V supply and 3.3 V logic**. Check its schematic before powering it. Disconnect the ESP32 and any other controller. Power off before changing connections. Check the pin 1 mark on **Pmod B** against [PYNQ-Z2 manual section 16, table 14](https://pynq.tue.nl/doc/pynqz2_user_manual_v1_0.pdf#page=24).

| Pmod B | FPGA pin | Sensor |
| --- | --- | --- |
| 1 | W14 | SCL |
| 2 | Y14 | SDA |
| 5 | Ground | GND and AD0 low for address 0x68 |
| 6 | 3.3 V | VCC on a compatible breakout |

SCL and SDA are open drain. Both require pull-ups to 3.3 V. Check whether the module already provides them. Never pull the FPGA pins up to 5 V. Leave INT unconnected. Use short leads. An unsupported breakout, another I²C controller, an incorrectly oriented header or incorrect pull-up voltage can damage hardware or prevent communication.

1. With the wiring checked, power the board and connect Vivado Hardware Manager over JTAG. Verify the target is the intended xc7z020. Use **Program Device** for volatile PL configuration only. This replaces the current PL design. Do not program flash.
2. Load the sensor diagnostic first. In the package this is `sensor/har.bit`. Hold BTN0 to clear the LEDs, then release it. Look for the heartbeat while stationary, then turn the sensor gently. Record the observed patterns in LD3 to LD0 order.
3. Only after checking the sensor, load `live/har.bit`. Allow startup and a complete 40-sample window. Use BTN0 to restart after changing the mounting. The sensor must stay connected throughout.
4. A persistently dark display is inconclusive. Check power, the target, BTN0 and the Ethernet PHY reference clock on H16. A persistent `1111` calls for debugging the sensor first. Power off before inspecting wiring. If available, check for idle-high lines, START and an ACK at 0x68 with a logic analyzer.
5. Record the image hash, observed LEDs, placement, axis orientation, actual activity and time. Keep personal recordings outside Git. Do not infer live accuracy from a single prediction.

### Sensor diagnostic

After startup (`0011`), LD3 changes every eight accepted readings, nominally every 0.4 s. LD2 through LD0 show the most recent reading. These are screening checks. They cannot establish calibration or activity.

| LD2..LD0 | Meaning |
| --- | --- |
| `001` | Acceleration magnitude within 0.85–1.15 g and no gyro axis above 20°/s in magnitude |
| `010` | At least one gyro axis above 20°/s in magnitude, taking priority over acceleration |
| `100` | Acceleration magnitude outside that band, below the rotation threshold |
| `111` with LD3 high | Sensor fault. The controller retries automatically |

### Live classifier

| LD3..LD0 | Meaning |
| --- | --- |
| `0000`, `0001` | Reset, then configuration |
| `0010` / `0011` | Collecting the first window. The pattern changes every four accepted samples |
| `1000`, `1001` | Walking, jogging |
| `1010`, `1011` | Typing, writing |
| `1100`, `1101` | Upstairs, downstairs |
| `1111` | Sensor or processor fault |

The last class stays visible while the next window fills. A sensor error invalidates it and discards the partial window. After recovery a new prediction requires 40 fresh samples. A processor watchdog or execution fault requires a reset. There is no stationary class, so a prediction while sitting still has no validation value. The model has [known confusion between walking and stairs](activity.md#measured-results).

## Acquisition and calibration

The [register controller](../rtl/mpu6050.sv) follows the [InvenSense register map, revision 4.2](https://www.sigmaelectronica.net/wp-content/uploads/2025/08/MPU-6000.pdf). The PL clocks the [I²C engine](../rtl/imu_i2c.sv) at 100 MHz using clock enables. Each quarter of a nominal 100 kHz bit lasts 250 clocks. Two-stage synchronizers sample both wires. The engine waits on stretched SCL, checks acknowledgments, issues a repeated START for reads, NACKs the last byte and issues STOP. It tries up to nine bus-clear clocks for SDA held low. This is a dedicated single-controller bus. A transaction times out after 8,001 quarter periods, about 20 ms. See also [NXP UM10204](https://www.nxp.com/docs/en/user-guide/UM10204.pdf).

| Register | Operation |
| --- | --- |
| 0x75 | Require WHO_AM_I = 0x68 before writing |
| 0x6B | Reset with 0x80, wait 100 ms, then wake with 0x01 |
| 0x1A, 0x19 | DLPF 5, sample divider 9 for a nominal 100 Hz internal update |
| 0x1B, 0x1C | Both zero for ±250°/s and ±2 g |
| 0x38 | Enable data ready with 0x01 |
| 0x3A–0x48 | Read status and 14 bytes together. Require fresh data, skip temperature and unpack signed big-endian axes |

All six persistent settings are read back. After warmup, burst starts are 5,000,000 clocks apart. The controller takes the latest available sample every 50 ms. It does not buffer the intervening sensor updates. An all-zero or all-one six-axis payload, a missing ready flag, failed transfer, missed deadline or unavailable consumer triggers a retry. By default, 16 identical complete readings also trigger recovery. The optional stale-frame tolerance defaults to one poll. Rail saturation is flagged internally and does not have its own LED code. There is no integrity code on these sensor bytes. A plausible corrupted value can still pass.

**Unit assumption.** The [BandX release](https://zenodo.org/records/14543551) supplies physical readings without raw register dumps. Inverting 9.80665/16384 m/s² per count and π/(180 × 131) rad/s per count put every held-out reading within 0.003018 counts of a signed integer. This is evidence for these scales. It does not establish a new device's orientation or bias. The separate [ESP32 capture sketch](capture.md) uses ±500°/s and records degrees/s. Do not feed that column directly to the BandX model.

## Integer feature datapath

The [extractor](../rtl/imu_features.sv) reuses one axis datapath and first-row initialization. It stores running statistics instead of the full window. For each axis, let S be the signed sum and Q the sum of squares over 40 readings.

The default extractor replaces the cut table with 24 pairs of fixed-point coefficients from `params.hex`. For the standard deviation it uses an integer square root with 12 fractional bits. A serial multiplier starts with the bias and adds or subtracts shifted coefficients for 35 cycles. Rounding to nearest with ties to even and INT8 saturation are applied to the resulting Q48 value. It matched every reconstructed validation byte. Arithmetic near a rounding boundary may differ from full precision on new recordings.

### Legacy cut-table path

Select `USE_CUT_ROM=1` on the feature module to compare the v1.0 path in simulation. Each implementation is tested against the same expected bytes.

| Output byte positions | Statistic | Integer compared to ROM cuts |
| --- | --- | --- |
| 0–5 | Mean | S + 2²¹ |
| 6–11 | Population standard deviation | 40Q − S² |
| 12–17 | Range | maximum − minimum |
| 18–23 | Mean absolute first difference | sum of 39 absolute changes |

For each output, [the generator](../scripts/live_imu.py) inverts the training normalization, scale 32 and round-to-nearest-even quantizer. It converts each decision boundary to a minimum integer metric. Standard deviation uses a squared nonnegative boundary, with negative thresholds always satisfied. Both 40Q and S² are bounded by 1,600 × 2³⁰, which fits 41 unsigned bits. A difference is computed with 17 signed bits to preserve the jump from −32,768 to 32,767.

The ROM has 24 × 256 entries of 41 bits. The generator uses exact ratios of the stored binary64 constants to avoid rounding a cut by one count. Eight successive comparisons choose the highest admissible biased code. Flipping bit seven gives a signed INT8 byte. This trades block RAM for elimination of runtime floating point, division and square root.

### Common classifier path

The [loader](../fpga/live_classifier.sv) writes six little-endian words while the CPU is reset. Only after all six writes does the [optimized firmware](inference.md) execute. Its watchdog allows 4,096 clocks. No prerecorded inputs are initialized in the live RAM.

## Reproduce

Install Python 3 with NumPy, Icarus Verilog and Yosys. Run from the repository root.

```sh
python3 scripts/regress.py
python3 scripts/live_imu.py fixture --simulate
yosys -c scripts/check_i2c.tcl
```

For the recorded run, first [generate the original BandX model and full test set](activity.md#reproduce-the-experiment). Run the following with the shared build directory. The optional nominal test adds over 35 million simulated cycles. The normal pin-level test uses shortened time intervals.

```sh
python3 scripts/live_imu.py bandx --nominal
vivado -mode batch -source scripts/build_pynq.tcl -tclargs bandx imu
vivado -mode batch -source scripts/build_pynq.tcl -tclargs bandx live
```

The diagnostic needs no trained model. Its output is `build/pynq-imu/har.bit`. The current classifier is `build/pynq-bandx-live-q48/har.bit`. The older `build/pynq-bandx-live` directory is not the Q48 output. The build script checks setup and hold and never programs a device. The original replay, fast replay and self-test modes remain separate.

For an additional check of the feature datapath after generic Yosys synthesis, run the following with Yosys 0.23 and its simulation library. The netlist retains generic arithmetic and memory cells. This tests synthesis transformations independently of Vivado routing.

```sh
cd build/live/bandx
yosys -p 'read_verilog -sv ../../../rtl/imu_features.sv; synth -top imu_features -run :fine; check -assert; write_verilog -noattr feature_coarse.v'
iverilog -g2012 -DPOST_SYNTH -s imu_features_tb -Pimu_features_tb.VECTORS=1248 -o ../../feature_coarse_tb /usr/share/yosys/simlib.v feature_coarse.v ../../../tb/imu_features_tb.sv
vvp ../../feature_coarse_tb
```

For a faster check of the same generic netlist, use Verilator from the same directory. The Q48 post-synthesis bench matched 29,952 bytes and 1,147 clocks per vector for each model. To repeat for the stair model, start in `build/live/stairs` and run the synthesis command there before compiling. These checks cover the generic netlist. The timing numbers below come from the separate Vivado implementation.

```sh
verilator --binary --timing -j 3 -Wno-fatal -DPOST_SYNTH --top-module imu_features_tb -GVECTORS=1248 --Mdir obj_coarse feature_coarse.v ../../../tb/imu_features_tb.sv -v /usr/share/yosys/simlib.v
./obj_coarse/Vimu_features_tb
```

## Clock stretching at the board clock ratio

The earlier [read-contention failure](clock-stretch.md) came from the simulated target. A separate timing sweep found a controller problem. In [the PR #15 implementation](https://github.com/shiventaparia/RISC-V-EdgeAI/blob/b7640ccdf13f8c1f28cdd7f5c46e7a435f76dc64/rtl/imu_i2c.sv), releasing SCL shortly before the sampling tick could leave just one 2.5 µs quarter before the next falling edge. The same issue affected the bus-clear pulse and STOP setup. Standard-mode I²C requires at least 4.0 µs for both SCL high and STOP setup. See [NXP UM10204, Table 11](https://www.nxp.com/docs/en/user-guide/UM10204.pdf#page=44).

The controller now checks synchronized SCL early in each quarter and clears that observation whenever it samples a low. A late rise defers the decision by a quarter. Normal high intervals still take 5 µs. The timeout continues counting during the wait. Repeated START already has a separate guard quarter.

![Simulated SCL high intervals before and after the late-release fix](images/scl-stretch.svg)

The [pin-level sweep](../tb/imu_i2c_timing_tb.sv) holds SCL low for 2,501 to 4,991 ns after the controller releases it, in 10 ns steps. Each of the 250 phases runs once with an address NACK and once with bus recovery. Two unstretched controls bring the total to 502 transactions. Each checks one SCL high interval and one STOP setup interval. The plot shows the data pulses. Bus-clear and STOP intervals matched those pulses at each tested phase.

| Digital simulation | Shortest SCL high | Shortest STOP setup | Violations / 1,004 checks |
| --- | ---: | ---: | ---: |
| PR #15 RTL | 2.529 µs | 2.529 µs | 592 |
| Fixed RTL | 4.389 µs | 4.389 µs | 0 |
| Fixed generic Yosys netlist | 4.389 µs | 4.389 µs | 0 |

Run `make i2c-timing` to simulate the RTL and generic netlist and compare the two CSVs in `build/i2c-timing/` byte for byte. `make mutate` deliberately removes the early check and requires the timing test to detect the fault. To reproduce the historical failure in a clone with the merge commit, run the following after `make i2c-timing`. The last command should fail with 592 violations.

```sh
git show b7640cc:rtl/imu_i2c.sv > build/i2c-timing/before.sv
iverilog -g2012 -s imu_i2c_timing_tb -o build/i2c-timing/before build/i2c-timing/before.sv tb/imu_i2c_timing_tb.sv
vvp build/i2c-timing/before +CSV=build/i2c-timing/before.csv
```

These results use digital edges and zero-delay logic. They do not include pad delays, analog rise times or metastability. At the bench, record the shortest high interval, low interval and STOP setup on the actual bus. A target that never stretches SCL can verify normal operation only.

## Verification record

- Reconstructing 49,920 six-axis rows from all 1,248 held-out windows preserved all 29,952 feature bytes. Every one of the 21,216 reference words matched the earlier replay, including mistakes. Accuracy remained 976/1,248 (78.21%).
- Icarus compared all feature bytes, hidden activations, logits and classes. From the final accepted sample edge inclusive, the Q48 vector took 1,147 clocks and the result took 2,434–2,467 clocks with the original model. The v1.0 cut-table path took 469 and 1,756–1,789 clocks respectively. These counts exclude sensor acquisition, the final I²C transfer and the LED update. The dominant input interval remains about two seconds per non-overlapping window.
- Synthetic checks exercised signed limits, constant inputs, abrupt steps, reset during accumulation, output stalls, partial input writes, CPU restart and a deliberately hung CPU.
- The [pin-level bench](../tb/live_system_tb.sv) exercised 159 accepted samples and three complete classifications in each accelerated run. It tested wrong device ID, NACK, readback mismatch, stale sample 40, invalid frames, clock stretching, stuck wires, mid-read timeout and recovery. A separate nominal run checked initialization, one stretched and one normal burst, SCL high and low minima and the 5,000,000-cycle poll interval.
- [Yosys temporal induction](../scripts/check_i2c.tcl) proved state and counter bounds, bus release, completion pulses, reset and progress toward timeout with arbitrary line values. It does not prove MPU6050 behavior or all I²C protocol rules.

### Integrated build in Vivado 2022.2

The original and stair-weighted Q48 classifiers each used 2,564 LUTs, 1,661 registers, six DSPs and 0.5 BRAM tiles. All 4,224 routable nets were routed. Setup and hold slack were +1.096 ns and +0.095 ns at 100 MHz. The sensor diagnostic used 445 LUTs, 379 registers, three DSPs and no BRAM. All 827 nets routed with +2.261 ns setup and +0.053 ns hold. See the [full comparison](upgrades.md).

### v1.0 reference builds in Vivado 2022.2

| Image on xc7z020clg400-1 | LUTs | Registers | DSPs | BRAM tiles | Setup | Hold | Routed nets |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Sensor check | 377 | 313 | 3 | 0 | +2.648 ns | +0.135 ns | 735/735 |
| Live classifier | 2,119 | 1,341 | 6 | 11 | +0.859 ns | +0.082 ns | 3,587/3,587 |

Both 100 MHz designs had zero routing errors and zero unconstrained internal endpoints. BTN0, open-drain I²C pins and LEDs are asynchronous interfaces excluded from synchronous timing. Both PL-only builds report ZPS7-1 for the absent processing system. The classifier has seven additional DSP pipelining warnings. The local Vivado launcher also reported a Tcl store permissions warning and used the installation store. Both bitstream writes completed with zero errors and zero critical warnings. [Selected reports and exact image hashes](live-reports.txt) identify the measured builds.
