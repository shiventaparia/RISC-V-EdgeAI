"""Compare external self-test LEDs in RTL and coarse Yosys simulation."""
import argparse
import re
import subprocess
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ["rtl/rv32_alu.sv", "rtl/rv32_decode.sv", "rtl/rv32_regfile.sv",
           "rtl/dot4_pipe.sv", "rtl/rv32_pipe5.sv", "fpga/har_system.sv"]
BENCH = ROOT / "tb/selftest_led_tb.sv"


def run(work, *args):
    return subprocess.run(args, cwd=work, check=True, timeout=180,
                          stdout=subprocess.PIPE, text=True).stdout


def simulate(work, expected, netlist):
    sources = ["-DPOST_SYNTH", "netlist.v"] if netlist else [ROOT / p for p in SOURCES]
    run(work, "iverilog", "-g2012", "-s", "selftest_led_tb", "-o", "boot", *sources, BENCH)
    output = run(work, "vvp", "boot", f"+LED={expected}")
    result = re.search(r"^LED=([01]{4}) clocks=(\d+)$", output, re.M)
    if not result:
        raise RuntimeError(output)
    return result[1], int(result[2])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dataset", choices=["fixture", "bandx"])
    args = parser.parse_args()
    src = ROOT / "build/profile" / args.dataset / "selftest"
    if not (src / "program.hex").is_file():
        parser.error(f"Run python3 scripts/profile_har.py {args.dataset} first")
    rom = (src / "program.hex").read_text().splitlines()
    ram = (src / "data.hex").read_text().splitlines()
    if len(rom) != 128 or len(ram) != 512 or int(rom[81], 16) != 0xecd112e3:
        raise ValueError("Unexpected self-test layout or record loop branch")
    sources = " ".join(f'"{(ROOT / p).as_posix()}"' for p in SOURCES)
    synth = (f"read_verilog -sv {sources}; "
             "chparam -set FAST_FETCH 1 -set OVERLAP_DOT4 1 -set SELFTEST 1 har_system; "
             "hierarchy -check -top har_system; synth -top har_system -noalumacc -run begin:fine; "
             "check -assert; write_verilog -noattr netlist.v")
    for case in ("normal", "skip", "hang"):
        with TemporaryDirectory(dir=ROOT / "build") as tmp:
            work = Path(tmp)
            words = rom.copy()
            if case == "skip":
                words[81] = f"{int(words[81], 16) ^ 0x1000:08x}"  # BNE -> BEQ
            if case == "hang":
                words[0] = "0000006f"  # JAL x0,0
            (work / "program.hex").write_text("\n".join(words) + "\n")
            (work / "data.hex").write_text("\n".join(ram) + "\n")
            expected = 14 if case == "normal" else 15
            rtl = simulate(work, expected, False)
            run(work, "yosys", "-q", "-p", synth)
            post = simulate(work, expected, True)
            if rtl != post or (rtl[1] == 32768) != (case == "hang"):
                raise ValueError(f"{case}: RTL {rtl}, coarse netlist {post}")
            print(f"BOOT PASS {case}: RTL and coarse netlist LED={rtl[0]} clocks={rtl[1]}", flush=True)


if __name__ == "__main__":
    main()
