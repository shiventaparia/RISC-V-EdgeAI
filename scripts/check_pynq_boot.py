"""Simulate PYNQ-Z2 replay and self-test with local Vivado clock models."""
import argparse
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from pynq_bundle import BUILD, ROOT, digest, require, reviewed


def boot(work, binary, *flags, negative=False):
    result = subprocess.run(["vvp", binary, *flags], cwd=work, text=True,
                            capture_output=True, timeout=120)
    log = result.stdout + result.stderr
    if negative:
        require(result.returncode != 0 and "BTN0 did not assert reset" in log,
                f"Disconnected-button control failed for the wrong reason or passed\n{log}")
        print("OPEN BTN0 rejected as expected")
    else:
        require(result.returncode == 0 and "BOOT PASS:" in log, log)
        print(next(line for line in log.splitlines() if "BOOT PASS:" in line))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vivado", type=Path, default=os.getenv("XILINX_VIVADO"),
                        help="Vivado installation directory (defaults to XILINX_VIVADO)")
    args = parser.parse_args()
    if not args.vivado:
        parser.error("Set XILINX_VIVADO or supply --vivado /path/to/Vivado/2022.2")
    src = args.vivado.resolve() / "data/verilog/src"
    models = [src / "glbl.v"] + [src/"unisims"/f"{part}.v"
                                 for part in ("PLLE2_BASE", "PLLE2_ADV", "BUFG")]
    if not all(path.is_file() for path in models):
        parser.error(f"Missing Vivado simulation models under {src}")
    reference = reviewed()
    for name in ("fast", "selftest"):
        inputs = BUILD / "profile/bandx" / name
        if not inputs.is_dir():
            parser.error("Generate the BandX ROMs with python3 scripts/profile_har.py bandx")
        with TemporaryDirectory(dir=BUILD) as tmp:
            work = Path(tmp)
            for filename in ("program.hex", "data.hex"):
                raw = (inputs/filename).read_bytes()
                require(digest(raw) == reference[name]["input_sha256"][filename],
                        f"{name}: unreviewed {filename}")
                (work/filename).write_bytes(raw)
            print(f"Checking {name}", flush=True)
            binary = work/"boot"
            subprocess.run(["iverilog", "-g2012", "-s", "glbl", "-s", "pynq_boot_tb",
                            f"-Ppynq_boot_tb.SELFTEST={int(name=='selftest')}", "-o", binary,
                            *sorted((ROOT/"rtl").glob("*.sv")), ROOT/"fpga/har_system.sv",
                            ROOT/"fpga/pynq_z2.sv", *models, ROOT/"tb/pynq_boot_tb.sv"],
                           cwd=work, timeout=60, check=True)
            boot(work, binary)
            if name == "fast":
                boot(work, binary, "+OPEN_BTN", negative=True)
            else:
                # Change only the temporary copy. This exits after record one.
                program = work/"program.hex"
                original = program.read_text().splitlines()
                words = original.copy()
                require(int(words[81], 16) == 0xecd112e3, "Unexpected record loop branch")
                words[81] = f"{int(words[81], 16) ^ 0x1000:08x}"
                program.write_text("\n".join(words)+"\n")
                boot(work, binary, "+SHORT_PROGRAM")
                # JAL x0,0 prevents all forward progress until the watchdog fires.
                original[0] = "0000006f"
                program.write_text("\n".join(original)+"\n")
                boot(work, binary, "+HUNG_PROGRAM")


if __name__ == "__main__":
    main()
