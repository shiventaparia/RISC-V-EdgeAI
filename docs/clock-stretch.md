# The ACK that looked like a short circuit

**Symptom.** A normal 15-byte MPU6050 burst worked. Stretch SCL just before the first status byte and the pin-level simulation stopped at bit zero with `read contention`. The failing run had already accepted 51 samples. The slave expected a one, yet the controller was pulling SDA low.

**The wrong guess.** The error message suggested the FPGA was driving SDA during a read. That would have been an ownership bug in the I²C state machine. Looking only at the failing bit made that explanation plausible. Counting SCL edges from the end of the stretch ruled it out.

![Old and corrected simulated SDA, SCL and drive-enable signals](media/stretch.svg)

**Evidence.** The slave was sending status byte `0x01`. In the failing trace the slave released SCL at 344 ns. It set the first data bit at 345 ns and only then started waiting for a rising edge. The controller had already seen the first edge. At 1,949 ns it was acknowledging a complete byte. The slave thought it was still transmitting bit zero. The low line was a legal ACK.

**Fix.** The simulated slave now starts its transmit task in parallel with the delayed clock release. It presents the first bit at 1 ns, waits for the actual edge at 344 ns and releases SDA after bit zero. The FPGA controller needed no change. The exact timestamps belong to the accelerated digital testbench.

Run `python3 scripts/fault_demo.py --reproduce-bug` from the repository root. The [testbench](../tb/live_system_tb.sv) deliberately restores the old ordering for one negative control. The script requires the expected failure, then runs the corrected slave and checks recovery from a real protocol fault in simulation. The two CSV traces are under `build/live/fixture`.

The practical lesson is to trace each endpoint's drive enable as well as the resolved line. A low wire alone cannot tell you which endpoint pulled it down or which bit it thought it was sending.
