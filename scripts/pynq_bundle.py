"""Package or verify the six PYNQ-Z2 designs against the reviewed configurations."""
import argparse
import hashlib
import json
import posixpath
import re
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import BadZipFile, ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
IMAGES = {
    # label: (Vivado output, expected top, input directory, build_pynq arguments)
    "sensor": ("imu", "pynq_imu_check", None, "bandx imu"),
    "live": ("bandx-live-q48", "pynq_live", "live/bandx", "bandx live"),
    "stairs": ("stairs-live-q48", "pynq_live", "live/stairs", "stairs live"),
    "fast": ("bandx-fast", "pynq_z2", "profile/bandx/fast", "bandx fast"),
    "selftest": ("bandx-selftest", "pynq_z2", "profile/bandx/selftest", "bandx selftest"),
    "energy": ("energy", "pynq_energy", "profile/bandx/fast", "bandx energy"),
}
REPORTS = ("timing", "route", "drc", "utilization", "clocks", "pins", "board_io")
DOCS = (
    "LICENSE", "docs/activity.md", "docs/live-imu.md", "docs/inference.md",
    "docs/energy.md", "docs/stairs.md", "docs/upgrades.md",
    "docs/images/dot4-overlap-wave.svg", "docs/images/i2c-recovery-wave.svg",
    "docs/images/memory-reduction.svg", "docs/images/confusion-matrix.svg",
    "docs/images/subject-accuracy.svg", "docs/images/quantization-ablation.svg",
    "docs/images/scl-stretch.svg",
)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def configuration(raw, top):
    """Read the length-delimited Vivado .bit fields, excluding build metadata."""
    header = bytes.fromhex("0009 0ff0 0ff0 0ff0 0ff0 00 0001")
    require(raw.startswith(header), "Invalid bitstream header")
    offset = len(header)
    fields = {}
    for tag in b"abcde":
        width = 4 if tag == ord("e") else 2
        start = offset + 1 + width
        require(start <= len(raw) and raw[offset] == tag, "Missing bitstream field")
        size = int.from_bytes(raw[offset + 1:start], "big")
        offset = start + size
        require(size and offset <= len(raw), "Truncated bitstream field")
        fields[chr(tag)] = raw[start:offset]
    require(offset == len(raw), "Trailing bitstream data")
    require(fields["a"].startswith((top+";").encode()) and fields["b"] == b"7z020clg400\x00",
            f"Expected {top} for the PYNQ-Z2")
    return fields["e"]


def report(path):
    text = path.read_text(encoding="latin1")
    text = re.sub(r"^\| Host\s*:.*$", "| Host         : [redacted]", text, flags=re.M)
    for original in (str(ROOT), ROOT.as_posix()):
        text = text.replace(original, "[project]")
    require(not re.search(r"(?i)[a-z]:[/\\]Users[/\\]|/home/|/mnt/[a-z]/Users/", text),
            f"Review local paths in {path.name}")
    return text


def check_board_io(name, text):
    """Require every expected stage link, with a measured setup and hold slack."""
    lines = text.splitlines()
    expected = ["startup 1", "startup 2", "startup 3"]
    if name in ("sensor", "live", "stairs"):
        expected.extend(["scl 1", "sda 1"])
    require(len(lines) == len(expected) + 2 and
            lines[0] == "BOARD_IO " + IMAGES[name][3] and lines[-1] == "PASS",
            f"{name} incomplete or mismatched board I/O report")
    links = {}
    for key, line in zip(expected, lines[1:-1]):
        match = re.fullmatch(rf"LINK {key} (\d+\.\d{{3}}) (\d+\.\d{{3}})", line)
        require(match, f"{name} invalid or missing link {key}")
        links[key] = dict(setup_ns=float(match[1]), hold_ns=float(match[2]))
    return links


def measurements(name, files, roms):
    """Use the same checks on local build products and on the files going to the lab."""
    top = IMAGES[name][1]
    raw = files[name+"/har.bit"]
    payload = configuration(raw, top)
    reports = {key: files[f"{name}/{key}.rpt"].decode("latin1") for key in REPORTS}
    links = check_board_io(name, reports["board_io"])
    timing, route = reports["timing"], reports["route"]
    require("All user specified timing constraints are met." in timing and
            "checking unconstrained_internal_endpoints (0)" in timing and
            re.search(r"\| Design\s+:\s+"+top+r"\s", timing) and
            re.search(r"^raw_clk\s+10\.000\s", reports["clocks"], re.M), f"{name} timing")
    require(not re.search(r"#\d+ (Critical Warning|Error)", reports["drc"]), f"{name} DRC")
    if name in ("sensor", "live", "stairs"):
        for pin, signal in (("W14", "scl"), ("Y14", "sda")):
            require(re.search(r"\| "+pin+r"\s+\| "+signal+r"\s", reports["pins"]), f"{name} {pin}")
    if name == "energy":
        require(re.search(r"\| T11\s+\| active\s", reports["pins"]), "Energy marker")

    def nets(label):
        match = re.search(label+r"\.+\s*:\s*(\d+)", route)
        require(match, f"{name} missing route count for {label}")
        return int(match[1])

    count = nets("fully routed nets")
    require(count > 0 and count == nets("routable nets") and nets("nets with routing errors") == 0,
            f"{name} incomplete route")
    # Individual path reports can include multiple setup paths before hold.
    summary = re.search(r"^[ \t]*WNS\(ns\).*WHS\(ns\).*\n[ \t-]+\n([^\n]+)", timing, re.M)
    require(summary, f"{name} missing design timing summary")
    row = summary[1].split()
    require(len(row) >= 8 and row[2] == row[6] == "0" and
            float(row[0]) >= 0 and float(row[4]) >= 0, f"{name} setup/hold failure")

    def resource(label):
        match = re.search(r"\| "+label+r" +\| +([.\d]+)", reports["utilization"])
        require(match, f"{name} missing resource count for {label}")
        return float(match[1])

    return dict(top=top, routed_nets=count, setup_ns=float(row[0]), hold_ns=float(row[4]),
                luts=int(resource("Slice LUTs")), registers=int(resource("Slice Registers")),
                dsp=int(resource("DSPs")), bram_tiles=resource("Block RAM Tile"),
                warnings=re.findall(r"^([A-Z0-9]+-\d+#\d+) Warning", reports["drc"], re.M),
                synchronizer_links=links, bitstream_sha256=digest(raw),
                configuration_sha256=digest(payload), input_sha256=roms)


def inspect(name, files):
    folder, top, inputs, _ = IMAGES[name]
    out = BUILD / ("pynq-" + folder)
    bit = out / "har.bit"
    files[name+"/har.bit"] = bit.read_bytes()
    checked = (out / "board_io.rpt").stat().st_mtime_ns
    for key in REPORTS:
        path = out / (key+".rpt")
        require(path.stat().st_mtime_ns <= checked <= bit.stat().st_mtime_ns,
                f"{name} stale I/O check or bitstream for {key}")
        files[name+"/"+path.name] = report(path).encode("latin1")
    roms = {}
    if inputs:
        required = ["data.hex", "program.hex"]
        if top == "pynq_live":
            required.append("params.hex")
        for filename in required:
            image = out / filename
            require(image.stat().st_mtime_ns <= bit.stat().st_mtime_ns and
                    image.read_bytes() == (BUILD / inputs / filename).read_bytes(),
                    f"{name} stale {filename}")
            roms[filename] = digest(image.read_bytes())
    return measurements(name, files, roms)


def bundle_links(markdown, files, revision):
    """Keep board docs and diagrams local. Link other files to the source tree."""
    moved = {"board-results.json": "../board-results.json", "board-start.txt": "../START-HERE.txt"}

    def resolve(match):
        target = match[1]
        if target.startswith(("#", "http:", "https:")):
            return match[0]
        filename, _, anchor = target.partition("#")
        link = moved.get(filename, filename)
        path = posixpath.normpath("docs/" + link)
        if path not in files:
            link = f"https://github.com/shiventaparia/RISC-V-EdgeAI/blob/{revision}/{path}"
        return "](" + link + ("#" + anchor if anchor else "") + ")"

    return re.sub(r"\]\(([^)\s]+)\)", resolve, markdown)


def reviewed():
    # The reference must come from the checkout, never from the ZIP under test.
    reference = json.loads((ROOT / "docs/board-results.json").read_bytes())
    require(set(reference) == set(IMAGES), "Incomplete docs/board-results.json")
    return reference


def check_results(results, reference):
    require(set(results) == set(reference) == set(IMAGES), "Expected all six board images")
    for name, actual in results.items():
        expected = reference[name]
        require(actual["configuration_sha256"] == expected["configuration_sha256"],
                f"{name}: configuration differs from docs/board-results.json. "
                f"Check the build for {IMAGES[name][3]} or inspect --candidate output.")
        # A rebuild can change the Vivado date/time header and full-file hash.
        # All configuration, ROM and implementation evidence must still agree.
        for field in sorted((actual.keys() | expected.keys()) - {"bitstream_sha256"}):
            require(field in actual and field in expected and actual[field] == expected[field],
                    f"{name}: {field} differs from docs/board-results.json")


def checksums(files):
    return "".join(f"{digest(files[k])}  {k}\n" for k in sorted(files)
                   if k != "SHA256SUMS.txt").encode()


def verify(path):
    """Verify a ZIP or freshly extracted directory without Vivado or local build outputs."""
    members = {*DOCS, "START-HERE.txt", "bench-log.csv", "board-results.json", "SHA256SUMS.txt"}
    for name in IMAGES:
        members.add(f"{name}/har.bit")
        members.update(f"{name}/{key}.rpt" for key in REPORTS)
    if path.is_dir():
        files = {k: (path/k).read_bytes() for k in members}
    else:
        with ZipFile(path) as z:
            require(sorted(z.namelist()) == sorted(members), "Missing, duplicate or extra ZIP entries")
            require(sum(i.file_size for i in z.infolist()) <= 64 * 1024**2, "Oversized board archive")
            files = {k: z.read(k) for k in members}
    require(checksums(files) == files["SHA256SUMS.txt"], "Bundle checksum mismatch")
    reference = reviewed()
    # The package omits raw ROMs. Their reported hashes must match the reviewed
    # inputs. The actual configuration payload is independently checked below.
    results = {n: measurements(n, files, reference[n]["input_sha256"]) for n in IMAGES}
    check_results(results, reference)
    require(results == json.loads(files["board-results.json"]),
            "Packaged manifest does not match the bitstreams, reports or reviewed ROM hashes")
    return results, len(members)-1


def package(candidate=False):
    files = {}
    results = {name: inspect(name, files) for name in IMAGES}
    # Class weighting changes the network, not its normalization or firmware.
    original, weighted = [results[k]["input_sha256"] for k in ("live", "stairs")]
    for key in ("params.hex", "program.hex"):
        require(original[key] == weighted[key], f"Model preprocessing or code changed in {key}")
    require(original["data.hex"] != weighted["data.hex"], "Expected distinct model weights")
    manifest = (json.dumps(results, indent=2)+"\n").encode()
    if candidate:
        path = BUILD / "board-results.candidate.json"
        path.write_bytes(manifest)
        print(f"Wrote {path} for review. No ZIP generated.")
        return
    check_results(results, reviewed())
    for p in DOCS:
        files[p] = (ROOT/p).read_bytes()
    files["START-HERE.txt"] = (ROOT/"docs/board-start.txt").read_bytes()
    files["board-results.json"] = manifest
    revision = "main"
    if (ROOT/".git").exists():
        try:
            revision = subprocess.check_output(
                ["git", "rev-parse", "--verify", "HEAD"], cwd=ROOT, text=True).strip()
        except (FileNotFoundError, subprocess.CalledProcessError):
            pass  # The board package can also be generated on a host without Git.
    for p in files:
        if p.endswith(".md"):
            files[p] = bundle_links(files[p].decode(), files, revision).encode()
    files["bench-log.csv"] = b"date_time,board_id,image_sha256,breakout,orientation,activity,LD3_to_LD0,heartbeat,reset_observation,notes\n"
    files["SHA256SUMS.txt"] = checksums(files)
    output = BUILD/"PYNQ-Z2-Q48.zip"
    with TemporaryDirectory(dir=BUILD) as tmp:
        staged = Path(tmp) / output.name
        with ZipFile(staged, "w", ZIP_DEFLATED) as z:
            for k,v in sorted(files.items()):
                z.writestr(k,v)
        verify(staged)
        staged.replace(output)
    (BUILD/"board-results.json").write_bytes(manifest)
    print(output, digest(output.read_bytes()))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify", type=Path, metavar="PATH",
                      help="Check a ZIP or fresh extraction against the checkout without writing")
    mode.add_argument("--candidate", action="store_true",
                      help="Write only the proposed results JSON for a new implementation")
    args = parser.parse_args()
    try:
        if args.verify is not None:
            results, count = verify(args.verify)
            print(f"Verified {len(results)} configurations and {count} checksums in {args.verify}")
            print("Image                 Setup ns   Hold ns   SHA-256 of har.bit")
            for name, info in results.items():
                print(f"{name+'/har.bit':20} {info['setup_ns']:+9.3f} {info['hold_ns']:+9.3f}"
                      f"   {info['bitstream_sha256']}")
        else:
            package(args.candidate)
    except (OSError, ValueError, BadZipFile) as exc:
        sys.exit(f"Board check failed: {exc}")


if __name__ == "__main__":
    main()
