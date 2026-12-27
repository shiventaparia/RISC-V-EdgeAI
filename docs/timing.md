# Timing experiments on xc7z020clg400-1

Vivado 2022.2 routed every core out of context with a 10 ns clock and 2 ns I/O budgets. Each run then rechecked the same routing at 20 ns. The first row was rerun from an isolated Git archive of the [original tree](https://github.com/shiventaparia/RISC-V-EdgeAI/tree/5de7ad66dd9cc5818dcdd645f3ac691095620652). It reproduced the [archived implementation report](implementation.md). The default core preserves that design's behavior. For an exact historical comparison use the archived source, since source layout and hierarchy can affect synthesis.

| Configuration | Source | LUTs | Slice FFs | DSPs | 100 MHz setup | Hold | 50 MHz setup |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Original | `5de7ad6` | 1,382 | 67 | 0 | −5.184 ns | +0.230 ns | +4.816 ns |
| Pipelined DSP before register-read change | `dfc3194` | 1,011 | 70 | 4 | −2.836 ns | +0.123 ns | +7.164 ns |
| LUT before physical optimization | `dfcdcf7` | 1,154 | 262 | 0 | −0.349 ns | +0.073 ns | +9.651 ns |
| LUT with physical optimization | `24f86f0` | 1,154 | 262 | 0 | +0.063 ns | +0.093 ns | +10.063 ns |
| DSP | `dfcdcf7` | 926 | 134 | 4 | +0.048 ns | +0.098 ns | +10.048 ns |
| DSP with six counters | `dfcdcf7` | 1,032 | 326 | 4 | +0.093 ns | +0.158 ns | +10.093 ns |
| Five-stage DSP | `58b445c` | 978 | 413 | 4 | +0.490 ns | +0.093 ns | +10.490 ns |

[Selected report rows](vivado-rows.txt) include the setup paths, timing endpoint counts, utilization, routing totals and DRC findings. The [integrated replay build](pynq.md) has a PLL, real memory interfaces and different external constraints. Its margin should be interpreted separately from the core measurements.

## What changed

1. The original critical path crossed the distributed register file, the multipliers and the reduction before register writeback. Registering the operands and products inside DOT4 moved the first DSP build's worst path to register-file read and store byte-enable generation. Setup still failed.
2. The pipelined configurations now capture register operands on the fetch handshake. This uses the otherwise idle register file and leaves the instruction cycle count unchanged. An aligned PC also allows the redirect alignment check to use only bit one. The new DSP configuration passed, while six LUT-mode setup endpoints still failed.
3. LUT mode alone uses Vivado's AggressiveExplore physical optimization after placement and again if setup slack is negative after routing. Both passes ran in the reported build. The 10 ns requirement and I/O budgets stayed fixed. The LUT and DSP results use different optimization settings.
4. The five-stage core separates decode, execution, memory and writeback. Its longest out-of-context path ends at the fetch output. Synchronous memory in the integrated design replaces those boundary assumptions.

## Limits and checks

All final configurations routed every routable net with zero routing errors. The out-of-context clock buffer and boundary locations are unspecified. Vivado warns about skew and incomplete boundary routing estimates. RTSTAT-10 and ZPS7-1 are present. DSP builds also report DPIP-1, DPOP-1 and DPOP-2. The DSP block count comes from the mapped design. Retiming and packing can move registers or adders into DSP blocks. A small positive margin does not guarantee closure with another memory or floorplan.

Use `vivado -mode batch -source scripts/implement.tcl -tclargs dsp` for the standard DSP run and substitute the [other mode names](../README.md) as needed. Inspect `timing.rpt`, `timing_50.rpt`, `paths.rpt`, `utilization.rpt`, `route.rpt` and `drc.rpt`. The script checks the expected DSP count and fails on negative 100 MHz setup or hold slack for the new designs. The original baseline retains the 50 MHz exit check.
