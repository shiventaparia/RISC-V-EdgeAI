# Where do the cycles go?

The [original four-way comparison](inference.md) changes one design choice at a time, in a fixed order. Both endpoints already execute DOT4. The 47.18% reduction is relative to the earlier five-stage DOT4 replay.

- Reusing and scheduling register operands cuts 262 loads to 152. This saves 658 cycles per input, about 57% of the reduction.
- Overlapping independent DOT4 instructions removes 120 cycles, about 10%.
- Switching the instruction ROM to an asynchronous read removes another 375.79 cycles on average, about 33%.

These are incremental measurements. Changing the order can change the attribution. The same 1,248 held-out inputs reproduce the fast endpoint cycle for cycle in the new benchmark.

## How much is DOT4 itself worth?

[The firmware generator](../scripts/har_image.py) emits both layers of the same 24 → 16 → 6 integer model. The scalar program uses no custom or M-extension instructions. It sign-extends a byte, adds shifted partial products for weight bits zero through six and subtracts the sign-bit contribution. It consumes four byte pairs per subroutine call. Both programs reuse packed layer inputs and load the same weights. They execute identical activation, clipping, maximum selection and output logic.

On **the same four-lane CPU**, scalar software takes 44,373,707 cycles and DOT4 takes 1,612,235. That is 27.52× for this particular shift-and-add implementation. The scalar subroutine has branch and call overhead. Against a hardware signed single-byte multiply the ratio is 1.89×. Neither ratio is an RV32IM comparison. A second run with the entire dot unit removed exactly reproduced the scalar cycle counts. Its smaller instruction set supplies the scalar area point below.

All six simulations use the same 256-word asynchronous instruction ROM and synchronous data RAM, including the 130-word single-lane program. The original 128-word replay remains the board default. Verilator 5.006 checked all 16 hidden bytes, six signed scores and the predicted class on every input. Each run makes 152 reads and 23 stores per window. The interval starts at internal reset release and ends on registered LED completion, excluding sensor and feature time. Icarus independently checks a smaller synthetic fixture in CI.

## CPU trade-off

![Scatter plot of mean simulated cycles against slice LUTs, with DSP counts](media/area.svg)

| Core | Mean cycles | Range | LUTs | FFs | DSPs | Setup / hold ns | Estimated MHz |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| RV32I software multiply | 35,555.85 | 35,544–35,577 | 976 | 411 | 0 | +0.602 / +0.105 | 106.41 |
| MUL8 | 2,437.85 | 2,426–2,459 | 998 | 411 | 1 | +0.493 / +0.104 | 105.19 |
| DOT2 | 1,673.85 | 1,662–1,695 | 1,009 | 411 | 2 | +0.192 / +0.126 | 101.96 |
| DOT4 | 1,291.85 | 1,280–1,313 | 969 | 411 | 4 | +0.243 / +0.117 | 102.49 |
| DOT4ACC | 1,095.85 | 1,084–1,117 | 1,056 | 443 | 4 | +0.783 / +0.108 | 108.50 |

Vivado 2022.2 routed each CPU out of context for xc7z020clg400-1 with a 10 ns constraint and a 2 ns boundary budget. The CPU figures exclude the board wrapper and memories. Estimated MHz is 1,000 divided by (10 − setup slack in ns). The estimate holds routing and I/O assumptions fixed. All five met the 100 MHz target. External paths in an out-of-context build have incomplete physical routing. No frequency sweep, board Fmax or power measurement is implied. [Machine-readable results](evaluation.json) include the event counts and slack.

A second lane saves 764 cycles per extra DSP. The next two together save 382, or 191 per additional DSP. The narrower cores require lane selection, so LUT counts alone do not describe the cost. During implementation Vivado retained a pass-through DSP when the unused lanes were tied low. Explicitly selecting the one- or two-lane reduction removed it. The build checks the DSP count.

## One change after profiling

The 152 loads comprise ten packed activation words, 22 biases and 120 weight words. The fast core has 175 data wait cycles including stores. The [profiler](../tb/replay_profile_tb.sv) attributes each decode dependency to the newest matching EX or MEM producer. Of 255.38 average events, 22 wait on dot results, 98 occur on ADDs consuming x4 from an arithmetic producer and 135.38 fall in the remaining group. Zero were attributed to load producers or coincident with a data wait. Loads are already serialized. Their cost is visible elsewhere.

The experimental accumulator removes 98 ADDs and exactly 98 dependency events on every window. It leaves 157.38 dependency events and the same memory traffic. That saves **196 cycles (15.17%)** for 87 LUTs and 32 registers. The routed frequency estimate increased by 6.01 MHz in this run. Placement variability makes that an observation, not a guaranteed gain.

The experimental cores share custom-0, funct7 zero. MUL8 uses funct3 0–3 to pick matching byte positions, and DOT2 uses 0–1 to pick matching halves. Standard DOT4 uses funct3 zero. When DOT_ACC is enabled, DOT4 also seeds a private 32-bit sum, and funct3 one adds the next signed dot modulo 2³². A destination of x0 suppresses the register write while still updating the sum. The last dot writes the sum, followed by one bias ADD. Reset clears the sum. A context switch would need to preserve or restart a chain. All shipped classifier images retain standard DOT4.

## Reproduce

First generate [the original model](activity.md). Install Verilator, a C++ compiler, make, Icarus, Yosys and Vivado 2022.2. Run the [fault demo](clock-stretch.md) once to capture the waveform data for the figure generator.

```sh
python3 scripts/compare_har.py full --verilator
for mode in scalar mul8 dot2 dot4 dot4acc
do
  vivado -mode batch -source scripts/implement.tcl -tclargs "$mode"
done
python3 scripts/fault_demo.py --reproduce-bug
python3 scripts/evaluation_figures.py
```
