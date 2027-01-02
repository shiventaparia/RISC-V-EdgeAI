"""Simulate all six PYNQ-Z2 board wrappers with local Vivado clock models."""
import argparse
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from pynq_bundle import BUILD, ROOT, digest, require, reviewed


def boot(work, binary, marker, *flags, negative=False):
    result = subprocess.run(["vvp", binary, *flags], cwd=work, text=True,
                            capture_output=True, timeout=180)
    log = result.stdout + result.stderr
    if negative:
        require(result.returncode != 0 and "BTN0 did not assert reset" in log,
                f"Disconnected-button control failed for the wrong reason or passed\n{log}")
        print("OPEN BTN0 rejected as expected")
    else:
        require(result.returncode == 0 and marker in log, log)
        print(next(line for line in log.splitlines() if marker in line))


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
    rtl = sorted((ROOT/"rtl").glob("*.sv"))
    fpga = sorted((ROOT/"fpga").glob("*.sv"))

    # 1) fast & selftest (pynq_z2)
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
                            *rtl, ROOT/"fpga/har_system.sv",
                            ROOT/"fpga/pynq_z2.sv", *models, ROOT/"tb/pynq_boot_tb.sv"],
                           cwd=work, timeout=60, check=True)
            boot(work, binary, "BOOT PASS:")
            if name == "fast":
                boot(work, binary, "BOOT PASS:", "+OPEN_BTN", negative=True)
            else:
                # Change only the temporary copy. This exits after record one.
                program = work/"program.hex"
                original = program.read_text().splitlines()
                words = original.copy()
                require(int(words[81], 16) == 0xecd112e3, "Unexpected record loop branch")
                words[81] = f"{int(words[81], 16) ^ 0x1000:08x}"
                program.write_text("\n".join(words)+"\n")
                boot(work, binary, "BOOT PASS:", "+SHORT_PROGRAM")
                # JAL x0,0 prevents all forward progress until the watchdog fires.
                original[0] = "0000006f"
                program.write_text("\n".join(original)+"\n")
                boot(work, binary, "BOOT PASS:", "+HUNG_PROGRAM")

    # 2) energy (pynq_energy)
    with TemporaryDirectory(dir=BUILD) as tmp:
        work = Path(tmp)
        inputs = BUILD / "profile/bandx/fast"
        for filename in ("program.hex", "data.hex"):
            raw = (inputs/filename).read_bytes()
            require(digest(raw) == reference["energy"]["input_sha256"][filename],
                    f"energy: unreviewed {filename}")
            (work/filename).write_bytes(raw)
        print("Checking energy", flush=True)
        binary = work/"boot"
        subprocess.run(["iverilog", "-g2012", "-s", "glbl", "-s", "pynq_energy_boot_tb",
                        "-o", binary, *rtl, ROOT/"fpga/har_system.sv",
                        ROOT/"fpga/pynq_z2.sv", ROOT/"fpga/energy.sv", *models,
                        ROOT/"tb/pynq_energy_boot_tb.sv"],
                       cwd=work, timeout=60, check=True)
        boot(work, binary, "ENERGY BOOT PASS:")

    # 3) sensor (pynq_imu_check), live & stairs (pynq_live)
    for name in ("sensor", "live", "stairs"):
        with TemporaryDirectory(dir=BUILD) as tmp:
            work = Path(tmp)
            if name != "sensor":
                dataset = "bandx" if name == "live" else "stairs"
                inputs = BUILD / "live" / dataset
                if not inputs.is_dir():
                    parser.error(f"Generate {inputs} with python3 scripts/live_imu.py {dataset}")
                for filename in ("program.hex", "data.hex", "params.hex"):
                    raw = (inputs/filename).read_bytes()
                    require(digest(raw) == reference[name]["input_sha256"][filename],
                            f"{name}: unreviewed {filename}")
                    (work/filename).write_bytes(raw)
                # Copy first window raw samples + expected reference for slave stimulus.
                (work/"raw.hex").write_text(
                    "\n".join((inputs/"raw.hex").read_text().splitlines()[:40]) + "\n",
                    encoding="ascii",
                )
                (work/"tests.hex").write_text(
                    "\n".join((inputs/"tests.hex").read_text().splitlines()[:17]) + "\n",
                    encoding="ascii",
                )
            print(f"Checking {name}", flush=True)
            binary = work/"boot"
            subprocess.run(["iverilog", "-g2012", "-s", "glbl", "-s", "pynq_sensor_boot_tb",
                            f"-Ppynq_sensor_boot_tb.LIVE={int(name!='sensor')}",
                            "-o", binary, *rtl, *fpga, *models,
                            ROOT/"tb/pynq_sensor_boot_tb.sv"],
                           cwd=work, timeout=60, check=True)
            boot(work, binary, "SENSOR BOOT PASS:")


if __name__ == "__main__":
    main()
