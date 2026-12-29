# Measuring incremental board energy

**No physical power or energy measurements are available.** This experiment measures the change at the board supply while the processor replays one fixed input. It includes the memory system, the batch controller, reset overhead and changes in regulator losses. It excludes live acquisition and feature extraction. A whole-board measurement cannot isolate CPU power.

## Workload

The [energy image](../fpga/energy.sv) uses the original trained model, optimized DOT4 firmware and the first selected BandX window. At 100 MHz it brackets 1,000,000 back-to-back runs with ten seconds of clocked idle on each side. The LEDs stay dark in all three intervals. During idle the processor is held in reset and the PLL continues to run. The active marker is registered on **Pmod B pin 3 (T11)**. See [board manual table 14](https://pynq.tue.nl/doc/pynqz2_user_manual_v1_0.pdf#page=24). Disconnect the sensor for this experiment. Use only a compatible high-impedance measurement input on the marker.

Icarus verified six runs in 7,734 active clocks with 720 DOT4 operations. The active interval includes one restart and one completion check per inference. The predicted marker width is 12.89 s at 100 MHz. A wrong class or timeout aborts the batch. The final LED code must be `1110`. Discard any faulted or incomplete run. Vivado routed the measurement design with 1,125 LUTs, 467 registers, four DSPs, +1.408 ns setup and +0.072 ns hold.

## Bench protocol

1. Generate the baseline images as in [the classifier instructions](activity.md). Run `python3 scripts/profile_har.py bandx` and `vivado -mode batch -source scripts/build_pynq.tcl -tclargs bandx energy`. The release includes the resulting image.
2. Log board input voltage and current on the same time base as the marker. Keep supply, peripherals, ambient conditions and JTAG state unchanged. Record instrument model, calibration, bandwidth, sample rate and absolute voltage/current errors. Confirm the measured input covers the full supply path.
3. Warm up the board, then restart with BTN0. Integrate the sample-wise product of voltage and current over the marker-high interval and divide by its measured duration. Use equal-length idle intervals on either side, avoiding reset and the final LED change. Check time alignment and gate shape. Repeat at least three times, preferably ten or more. Repeat the idle-only measurement to establish the noise floor.
4. Save one row per independent batch in a local CSV under `build/`. Use the header below. The LED field records the final observed value.

```csv
before_W,active_W,after_W,gate_s,led
```

Run `python3 scripts/energy.py build/measurements.csv --watt-error W --second-error S` with the instrument's absolute mean-power and time error bounds in place of W and S.

For each batch, subtract the mean of the two idle powers from active power. Multiply by measured gate duration, divide by 1,000,000 completed inferences and convert joules to µJ. Report the mean, sample standard deviation divided by √n and the separate error allowance. The latter propagates twice the absolute power error plus half the observed idle drift, including the timing error cross term. It assumes the bracketing idle measurements reasonably capture thermal drift. It cannot cover unobserved transients or systematic setup errors.

A result within two standard errors plus this allowance is flagged unresolved. Retain negative differences. Publish raw traces and the uncertainty assumptions alongside any measured number.
