# Baseline implementation

Vivado 2022.2, xc7z020clg400-1, rv32_core out of context. The RTL is unchanged from 51c0142. The [implementation script](../scripts/implement.tcl) applies a 2 ns delay to each data interface, routes at 100 MHz and rechecks the same placement at 50 MHz.

| Clock | Setup slack | Hold slack | Setup failures |
| --- | ---: | ---: | ---: |
| 100 MHz | -5.184 ns | +0.230 ns | 208 / 893 |
| 50 MHz | +4.816 ns | +0.230 ns | 0 / 893 |

The 100 MHz target fails. The longest setup path starts at instruction bit 17, reads the distributed register file, traverses the DOT4 multiplier and summation logic and ends at the register file write port. Of 14.925 ns of data path delay, 9.121 ns is routing. The next experiment should split the multiply and reduction stages and measure the extra cycles.

After routing the core uses 1,382 LUTs (44 for memory), 67 slice registers, zero DSP blocks and zero block RAM tiles. External memories are excluded. All 1,500 routable nets routed.

## Interpretation

The clock buffer location and boundary pin locations are unspecified. Vivado warns that clock skew and boundary routing estimates are incomplete. RTSTAT-10 flags unloaded outputs and ZPS7-1 flags the absent Zynq processing system. The 50 MHz result is provisional until the integrated design is routed and tested. No bitstream was generated.

[Simulation log](https://github.com/shiventaparia/RISC-V-EdgeAI/actions/runs/52124508057) covers the ALU, DOT4, the scalar and packed programs, 4,128 modeled execution steps and stalled transactions.

## Selected Vivado report rows

Timing rows start with clock, WNS, TNS, failing setup endpoints, total endpoints, WHS and THS. The first source and destination pair is the setup path, the second is hold.

```text
timing.rpt
cpu                -5.184     -425.034                    208                  893        0.230        0.000                      0                  893        3.750        0.000                       0                   155
  Source:                 ir_reg[17]/C
  Destination:            rf/regs_reg_r1_0_31_18_23/RAMC/I
  Source:                 fault_reg/C
  Destination:            fault_reg/D
timing_50.rpt
cpu                 4.816        0.000                      0                  893        0.230        0.000                      0                  893        8.750        0.000                       0                   155
  Source:                 ir_reg[17]/C
  Destination:            rf/regs_reg_r1_0_31_18_23/RAMC/I
  Source:                 fault_reg/C
  Destination:            fault_reg/D
utilization.rpt
| Slice LUTs                 | 1382 |     0 |          0 |     53200 |  2.60 |
| Slice Registers            |   67 |     0 |          0 |    106400 |  0.06 |
| Slice Registers                            |   67 |     0 |          0 |    106400 |  0.06 |
| Block RAM Tile |    0 |     0 |          0 |       140 |  0.00 |
| DSPs      |    0 |     0 |          0 |       220 |  0.00 |
route.rpt
       # of routable nets..................... :        1500 :
           # of fully routed nets............. :        1500 :
       # of nets with routing errors.......... :           0 :
drc.rpt
| RTSTAT-10 | Warning  | No routable loads  | 1          |
| ZPS7-1    | Warning  | PS7 block required | 1          |
```
