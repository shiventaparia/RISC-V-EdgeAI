PYTHON ?= python3
IVERILOG ?= iverilog
VVP ?= vvp
YOSYS ?= yosys

RTL := $(sort $(wildcard rtl/*.sv))

.PHONY: all regress diff profile live soc formal lint coverage mutate portable metrics ci clean

all: ci

regress:
	$(PYTHON) scripts/regress.py
	$(PYTHON) scripts/test_energy.py
	$(PYTHON) scripts/test_pynq_bundle.py
	$(PYTHON) scripts/test_stair_features.py

diff:
	$(PYTHON) scripts/rv32_iss.py --out build/diff
	$(IVERILOG) -g2012 -s diff_tb -Pdiff_tb.PIPE5=0 -o build/diff_core $(RTL) tb/diff_tb.sv
	$(VVP) build/diff_core
	$(IVERILOG) -g2012 -s diff_tb -Pdiff_tb.PIPE5=1 -Pdiff_tb.OVERLAP_DOT4=0 -o build/diff_p5 $(RTL) tb/diff_tb.sv
	$(VVP) build/diff_p5
	$(IVERILOG) -g2012 -s diff_tb -Pdiff_tb.PIPE5=1 -Pdiff_tb.OVERLAP_DOT4=1 -o build/diff_p5_ov $(RTL) tb/diff_tb.sv
	$(VVP) build/diff_p5_ov

profile:
	$(PYTHON) scripts/har_image.py
	$(PYTHON) scripts/profile_har.py fixture
	$(PYTHON) scripts/check_selftest.py fixture
	$(PYTHON) scripts/compare_har.py fixture

live:
	$(PYTHON) scripts/check_sensor_schema.py
	$(PYTHON) scripts/live_imu.py fixture --simulate
	$(PYTHON) scripts/compare_features_area.py

.PHONY: i2c-timing
i2c-timing:
	mkdir -p build/i2c-timing
	$(IVERILOG) -g2012 -s imu_i2c_timing_tb -o build/i2c-timing/rtl rtl/imu_i2c.sv tb/imu_i2c_timing_tb.sv
	$(VVP) build/i2c-timing/rtl +CSV=build/i2c-timing/rtl.csv
	$(YOSYS) -q -p 'read_verilog -sv rtl/imu_i2c.sv; synth -top imu_i2c; write_verilog -noattr build/i2c-timing/netlist.v'
	$(IVERILOG) -g2012 -s imu_i2c_timing_tb -o build/i2c-timing/gates build/i2c-timing/netlist.v tb/imu_i2c_timing_tb.sv
	$(VVP) build/i2c-timing/gates +CSV=build/i2c-timing/gates.csv
	cmp build/i2c-timing/rtl.csv build/i2c-timing/gates.csv

soc:
	$(PYTHON) scripts/gen_soc_test.py
	$(IVERILOG) -g2012 -s soc_tb -o build/soc_tb $(RTL) fpga/edgeai_soc.sv tb/soc_tb.sv
	$(VVP) build/soc_tb
	$(IVERILOG) -g2012 -Psoc_tb.ACK_PUSH=1 -s soc_tb -o build/soc_edge_tb $(RTL) fpga/edgeai_soc.sv tb/soc_tb.sv
	$(VVP) build/soc_edge_tb

.PHONY: firmware
firmware:
	$(MAKE) -C fw
	mkdir -p build/soc_c
	cp fw/build/har.hex build/soc_c/soc_prog.hex
	$(PYTHON) -c 'from pathlib import Path; Path("build/soc_c/soc_data.hex").write_text("00000000\n"*1024)'
	$(IVERILOG) -g2012 -DC_FIRMWARE -s soc_tb -o build/soc_c_tb $(RTL) fpga/edgeai_soc.sv tb/soc_tb.sv
	$(VVP) build/soc_c_tb
	$(IVERILOG) -g2012 -DC_FIRMWARE -Psoc_tb.ACK_PUSH=1 -s soc_tb -o build/soc_c_edge_tb $(RTL) fpga/edgeai_soc.sv tb/soc_tb.sv
	$(VVP) build/soc_c_edge_tb

formal:
	$(YOSYS) -q -c scripts/check_overlap.tcl
	$(YOSYS) -q -c scripts/check_i2c.tcl
	$(YOSYS) -q -c scripts/check_dot4_equiv.tcl
	$(YOSYS) -q -c scripts/check_dot4_dual.tcl
	$(YOSYS) -q -c scripts/check_rvfi.tcl

lint:
	$(PYTHON) scripts/verilator_check.py lint

coverage:
	$(PYTHON) scripts/verilator_check.py coverage

.PHONY: dual-exhaustive
dual-exhaustive:
	mkdir -p build/dual
	verilator --cc --exe --build --top-module dot4_dual_dsp --Mdir build/dual rtl/dot4_dual_dsp.sv $(CURDIR)/tb/dual_exhaustive.cpp
	build/dual/Vdot4_dual_dsp

mutate:
	$(PYTHON) scripts/mutate_check.py

portable:
	$(YOSYS) -q scripts/portable.ys

metrics:
	$(PYTHON) scripts/check_metrics.py

.PHONY: asic-test
asic-test:
	mkdir -p build/asic/rtl build/asic/tb
	cp asic/chip.toml build/asic/
	cp rtl/dot4_pipe.sv build/asic/rtl/
	cp asic/macro_tb.v build/asic/tb/
	$(IVERILOG) -g2012 -s macro_tb -o build/macro_tb build/asic/rtl/dot4_pipe.sv build/asic/tb/macro_tb.v
	$(VVP) build/macro_tb

ci: regress diff profile live soc formal lint coverage mutate portable metrics asic-test dual-exhaustive

clean:
	rm -rf build
