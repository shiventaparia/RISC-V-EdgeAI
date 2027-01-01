# Classifier latency and board self-test

The fast five-stage configuration uses **47.18% fewer simulated cycles** on the same 1,248 [held-out BandX windows](activity.md). The integer model and all its predictions are unchanged. Classification accuracy remains 976/1,248 (78.21%). A correct hardware implementation also reproduces the model's mistakes.

## Measuring one window

[The profiler](../tb/replay_profile_tb.sv) instantiates the board's ROM, byte-write RAM, CPU and LED logic. It preloads one quantized input under reset and clears the output buffer to unknown values. The measured interval starts on the first rising edge after internal reset release and ends when LD3 is first asserted. It includes EBREAK and the registered LED update. It excludes input acquisition, feature calculation, input loading and PLL startup.

Each case checks 16 hidden bytes, six signed scores and one predicted class against the integer reference. The comparison uses exactly the same per-window records in every row. The first row reproduces the original `b0d61ab` replay cycle counts on every window.

| Configuration | Total clocks | Mean | Minimum | Maximum | Loads per window |
| --- | ---: | ---: | ---: | ---: | ---: |
| Original firmware and CPU | 3,052,165 | 2,445.645 | 2,432 | 2,468 | 262 |
| Register reuse and scheduling | 2,230,981 | 1,787.645 | 1,774 | 1,810 | 152 |
| Also overlap DOT4 | 2,081,221 | 1,667.645 | 1,654 | 1,690 | 152 |
| Also use asynchronous ROM | 1,612,235 | 1,291.855 | 1,280 | 1,313 | 152 |

All counts come from Icarus 11.0 simulation. Each configuration issues 120 DOT4 operations and commits 23 stores per window. Dividing the original total by the fast total gives 1.893×. At a 10 ns period, the last row corresponds to approximately 12.92 µs of core-system time. No physical latency was measured.

### Why the counts change

- **Firmware** loads six packed words once for the hidden layer, then four once for the output layer. These replace 120 activation loads. The other 142 loads fetch weights and biases. The schedule uses x14–x19 for activations, x20–x25 for weights and x26–x31 for products. It interleaves accumulation with independent DOT4 operations. Both images contain 70 instructions before padding.
- **CPU** starts a DOT4 on the accepted decode edge. Products and reduction travel alongside the [usual EX and MEM stages](architecture.md#overlapping-dot4). On this schedule that saves another 120 cycles per window. In an independent stress stream both LUT and DSP modes sustained 17 consecutive issues.
- **Instruction fetch** reads the small 128-word ROM combinationally. The byte-write data RAM remains synchronous. Removing the instruction wait exposes more dependencies, so the average dependency count rises from 67.69 to 255.38. The profiler counts overlapping events independently. They cannot be added to reconstruct total clocks.

### Reproduce

With Python 3, Icarus and Yosys on the path, run the deterministic checks from the repository root.

```sh
python3 scripts/regress.py
make profile
yosys -c scripts/check_overlap.tcl
yosys -q scripts/portable.ys
```

The [induction check](../scripts/check_overlap.tcl) passed locally with Yosys 0.23 at induction length two and in [GitHub Actions with Yosys 0.52](https://github.com/shiventaparia/RISC-V-EdgeAI/actions/runs/52243354445). It checks pipeline control and register destination alignment. CI also runs the arithmetic stress test, synthetic benchmark and intentional self-test corruptions. Run the following after [generating the trained images](activity.md#reproduce-the-experiment).

```sh
python3 scripts/profile_har.py bandx
python3 scripts/profile_har.py full
```

The first command prepares the single-window and diagnostic builds using the 12-window sample. The second benchmarks all 1,248 windows. The profiler writes per-window CSV files to `build/profile/<dataset>/<configuration>/profile.csv` and fails on missing cases, mismatched results, incorrect transfer counts or per-window regressions. No real recordings or model images are checked in.

## Board self-test

The separate diagnostic image boots the CPU into an 86-instruction program. It visits the first two held-out windows from each of the six true activity classes. Test records occupy 816 bytes starting at byte 640 in a 2 KiB RAM. Each record contains six input words followed by four packed hidden words, six scores and the predicted class. After each inference the program reads all eleven output words back from the scratch buffer and compares them with the reference. The first mismatch raises an ECALL fault. The program ends by writing completion code 6 and halting normally.

### A false pass after just one window

On the [PR #16 baseline](https://github.com/shiventaparia/RISC-V-EdgeAI/blob/efe742d635dedcd663324a4234c8e2c02113333e/fpga/har_system.sv), flipping bit 12 of instruction word 81 changed the outer loop from BNE to BEQ. The CPU reached the normal completion store and EBREAK after one record. The LEDs showed success at cycle 1,480 despite 121 missing comparisons.

The [hardware monitor](../fpga/har_system.sv) only exists when `SELFTEST=1`. It observes completed data transfers. Each valid class store starts a sequence of eleven alternating reads from scratch words 6–16 and the corresponding reference words. The monitor checks their addresses and 32-bit values, skipping the six input words between reference records. Completion code 6 is valid only after the last comparison at reference word 363. Extra accesses after the code invalidate the run. Firmware can still trap a mismatch itself. The LED verdict is reported on halt or timeout.

| BandX simulation | Windows | Reference reads | PR #16 LEDs | Monitored LEDs |
| --- | ---: | ---: | --- | --- |
| Normal boot | 12 | 132 | `1110` | `1110` |
| Skip the outer loop | 1 | 11 | `1110` | `1111` |
| Skip the inner loop | 12 | 12 | `1110` | `1111` |
| Compare scratch against itself | 12 | 0 | `1110` | `1111` |
| Disable the mismatch branch and flip the final reference bit | 12 | 132 | `1110` | `1111` |
| Loop at the reset vector | 0 | 0 | `0000` at 40,000 clocks | `1111` at 32,768 clocks |

The watchdog counts elapsed clocks even when instruction fetch continues. It latches failure after 327.68 µs at 100 MHz. In simulation, restoring the stalled program let all 12 windows finish but left the error visible until reset. A stopped clock cannot advance the watchdog. This monitor checks a specific memory protocol, shares RAM with the CPU and cannot rule out common-mode errors or prove that every instruction executed.

The [self-test bench](../tb/board_selftest_tb.sv) independently checked 1,440 DOT4 issues and 132 comparisons. The BandX run displayed success after 17,687 simulated cycles. Injecting a one-bit error into a hidden word in record 1, a score in record 6 or the prediction in record 12 produced the expected fault at the exact comparison. Another run after reset passed. These are simulation results.

After generating the 12-window BandX inputs, run the extended check from the repository root.

```sh
python3 scripts/profile_har.py bandx --sweep-selftest
python3 scripts/check_selftest.py bandx
```

The sweep disabled the mismatch branch and flipped bit zero of each of the 132 reference words in a separate boot. Hardware rejected all 132 cases even though firmware still stored 6 and halted without a fault. This sweep covers one bit position per reference word. The [external LED bench](../tb/selftest_led_tb.sv) runs without internal probes. Normal, shortened and hung programs were separately elaborated in RTL and coarse Yosys logic. Both simulations agreed on `1110` at 17,687 clocks, `1111` at 1,480 and `1111` at 32,768 respectively. These are functional simulations without routing delays.

### Building the board images

From Vivado 2022.2, run the following after the 12-window BandX profiling step.

```sh
vivado -mode batch -source scripts/implement.tcl -tclargs overlap
vivado -mode batch -source scripts/build_pynq.tcl -tclargs bandx fast
vivado -mode batch -source scripts/build_pynq.tcl -tclargs bandx selftest
```

The build scripts do not program the board. Use the [JTAG and clock checklist](pynq.md#hardware-check-still-required) when a PYNQ-Z2 is available. Read LD3 down to LD0. Use the diagnostic first.

| Image | Expected after startup | Other states |
| --- | --- | --- |
| `build/pynq-bandx-selftest/har.bit` | `1110` after all comparisons pass | `1111` indicates a detected error |
| `build/pynq-bandx-fast/har.bit` | `1000` for the first window, class 0 | `1111` indicates a detected error |

Hold BTN0 to reset, then release it to repeat. The LEDs should clear during reset. A persistent dark display is inconclusive. Check the reference clock and reset and investigate any hang. Neither image receives a live sensor stream.

## Implementation results

The [current self-test](board-results.json) routed at 100 MHz with +1.780 ns setup and +0.094 ns hold slack. It uses 1,156 LUTs, 486 registers, four DSPs and half a BRAM tile. Compared with [PR #16](https://github.com/shiventaparia/RISC-V-EdgeAI/blob/efe742d635dedcd663324a4234c8e2c02113333e/docs/board-results.json), the hardware check costs 58 LUTs and 65 registers. Program and data hashes are unchanged. All 1,765 routable nets were routed. Physical board testing is pending.

### Earlier reference builds

[Selected Vivado results and image checksums](inference-reports.txt) record the critical paths and the exact files used in these runs.

Vivado 2022.2, xc7z020clg400-1, 100 MHz. The isolated core uses a 2 ns boundary budget. The two integrated builds use the board PLL and include the memory system. Both have zero unconstrained internal endpoints. The button and LED interfaces are asynchronous and excluded as in the [original build](pynq.md).

| Design | Source | LUTs | Registers | DSPs | BRAM tiles | Setup | Hold | Routed nets |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Overlap CPU, out of context | `a7c550f` | 969 | 411 | 4 | 0 | +0.243 ns | +0.117 ns | 1,474/1,474 |
| Fast replay | `c9ea149` | 1,060 | 413 | 4 | 0.5 | +1.437 ns | +0.101 ns | 1,649/1,649 |
| Firmware self-test | `326d60d` | 1,098 | 421 | 4 | 0.5 | +1.183 ns | +0.049 ns | 1,668/1,668 |

Both board bitstreams were generated with zero errors and four DRC warnings. DPIP-1, DPOP-1 and DPOP-2 concern DSP register placement. ZPS7-1 flags the absent processing system. The self-test has only 49 ps of hold margin. Recheck both paths after changes to RTL, memory initialization or constraints. The original board build remains available with `-tclargs bandx`.
