# PYNQ-Z2 original recorded-window replay

For the optimized replay and the 12-window firmware diagnostic, see the [replay builds](inference.md#board-self-test). For sensor input and hardware feature extraction, see the [live builds](live-imu.md). This page preserves the original build and its measurements.

This PL-only build runs the five-stage CPU from a 128-word instruction ROM, with a 256-word data RAM and a trained INT8 model. The memory interface acknowledges each request on the cycle following issue. The bitstream contains a single prerecorded feature vector. It does not connect to a live sensor, configure the Zynq processing system or require an operating system.

## Build and simulation

First generate the [BandX image](activity.md) and run the recorded-data tests. Then run this from a Vivado 2022.2 command shell in the project root.

```sh
vivado -mode batch -source scripts/build_pynq.tcl -tclargs bandx
```

The output is `build/pynq-bandx/har.bit`. The script copies the two hex files alongside the reports, checks setup and hold and runs bitstream generation. It never connects to hardware. For an offline smoke test run `python3 scripts/regress.py` and substitute `fixture` for `bandx` in the Vivado command. The fixture uses random weights and has no activity interpretation.

The [system test](../tb/har_system_tb.sv) uses the same memory files and checks restart mid-program, restart after EBREAK, all result words and the final LED value. It drives the 100 MHz core clock directly. It does not simulate PLL lock or electrical pin behavior.

## Implementation evidence

Vivado 2022.2 targeted xc7z020clg400-1. The board design at `494e296` routes 1,695 of 1,695 routable nets, with zero routing errors. The 8 ns reference drives a PLL with a 10 ns output period. Timing covers the integrated memories and CPU.

| Post-route measurement | Result |
| --- | ---: |
| Setup slack, hold slack | +1.383 ns, +0.073 ns |
| Failing setup and hold endpoints | 0 and 0 of 1,769 |
| Unconstrained internal endpoints | 0 |
| Slice LUTs, slice registers | 1,065 and 446 |
| DSP48E1, block RAM tiles | 4 and 0.5 |

The worst setup path runs from an EX operand register to PC clock enable. The only external data ports are the asynchronous BTN0 input through a synchronizer and four human-visible LEDs. Their paths are excluded from synchronous timing. Vivado reports one input and four outputs without interface delays. No CPU or memory paths were exempted.

Bitstream generation completed with zero errors, zero critical warnings and four warnings. DPIP-1, DPOP-1 and DPOP-2 flag DSP register placement. ZPS7-1 flags the absent processing system. The REQP-32 advisory concerns DSP power. These reports establish a routed image, with physical startup and operation still untested.

The locally generated BandX bitstream is 4,045,667 bytes. Its SHA-256 is `8376307079a3245e151ea2a2d068d2088871cd980f1afdaa8563252ca7d65df0`. Bitstream metadata can change between builds. The data and program image hashes for this run were `d95ff5476f0353c7241b7fd5fe088b82c348700d74d353da538deac056b80aeb` and `a8b84283d9d7fe9e20e8d810579bb83eca877cd60f42c1db00cf5bfe9dd2799f`.

## Hardware check still required

1. Use a PYNQ-Z2 with a working JTAG connection. Confirm the target is xc7z020 in Vivado Hardware Manager. Programming the PL replaces its current configuration until reconfigured or power-cycled. No flash write is needed.
2. Program the BandX bitstream. Read LD3 down to LD0. After startup, expect `1000` for class 0, walking. LD3 marks completion and LD2–LD0 encode the class. The fixture instead expects `1010`. The reserved pattern `1111` indicates a fault or missing result.
3. Hold BTN0 to reset, then release to replay. All four LEDs should go dark during reset and return to the same value. The simulation took 2,438 clocks from release of internal reset to the BandX result. This excludes PLL startup, synchronizer delay, sensor sampling and feature extraction.
4. If the LEDs stay dark, verify the reference clock and reset before interpreting a classifier result. Log the image hash and observed LED sequence before claiming a board pass.

Pin locations follow [AMD XUP's PYNQ-Z2 example](https://github.com/Xilinx/xup_fpga_vivado_flow/blob/main/source/pynq-z2/lab5/uart_led_pins_pynq.xdc). The [PYNQ-Z2 manual, section 5](https://pynq.tue.nl/doc/pynqz2_user_manual_v1_0.pdf#page=9) explains the H16 reference clock. It comes from the Ethernet PHY and can stop if the PHY is held in reset.
