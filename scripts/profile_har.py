"""Benchmark four replay configurations and check every output word."""
import argparse
import csv
import shutil
from statistics import mean

from har_image import ROOT, TEST_BASE, TEST_COUNT, TEST_STRIDE, program_words
from regress import simulate


def prepare(source, out, reuse):
    out.mkdir(parents=True, exist_ok=True)
    for name in ("tests.hex", "data.hex"):
        shutil.copyfile(source / name, out / name)
    original = [int(s, 16) for s in (source / "program.hex").read_text().splitlines()]
    if original != program_words():
        raise ValueError("Expected the original firmware in the source directory")
    (out / "program.hex").write_text(
        "".join(f"{word:08x}\n" for word in program_words(reuse=reuse)), encoding="ascii")


def prepare_selftest(source, out):
    out.mkdir(parents=True, exist_ok=True)
    data = (source / "data.hex").read_text().splitlines()
    tests = (source / "tests.hex").read_text().splitlines()
    if len(data) != 256 or len(tests)*4 != TEST_COUNT*TEST_STRIDE:
        raise ValueError("Expected one replay image and 12 input/output records")
    words = data[:TEST_BASE//4] + tests
    words += ["00000000"] * (512-len(words))
    (out / "data.hex").write_text("\n".join(words)+"\n", encoding="ascii")
    (out / "program.hex").write_text(
        "".join(f"{word:08x}\n" for word in program_words(reuse=True, selftest=True)),
        encoding="ascii")
    shutil.copyfile(source / "tests.hex", out / "tests.hex")


def measure(source, destination, count, reuse, overlap=0, fast_fetch=0):
    prepare(source, destination, reuse)
    simulate("replay_profile_tb", cwd=destination, VECTORS=count, timeout=600,
             OVERLAP_DOT4=overlap, FAST_FETCH=fast_fetch)
    with (destination / "profile.csv").open() as f:
        rows = [{k: int(v) for k, v in row.items()} for row in csv.DictReader(f)]
    if [r["window"] for r in rows] != list(range(count)):
        raise ValueError("Incomplete profile")
    if any(r["loads"] != (152 if reuse else 262) for r in rows):
        raise ValueError("Unexpected number of data reads")
    cycles = [r["cycles"] for r in rows]
    print(f"{destination.name}: {count} windows, {sum(cycles)} clocks, "
          f"mean {mean(cycles):.3f}, range {min(cycles)}..{max(cycles)}", flush=True)
    return rows


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("dataset", choices=["fixture", "bandx", "full"])
    parser.add_argument("--sweep-selftest", action="store_true",
                        help="Corrupt each of the 132 self-test reference words in turn")
    args = parser.parse_args()
    if args.sweep_selftest and args.dataset == "full":
        parser.error("The board self-test uses the 12-window fixture or bandx image")
    source = ROOT / "build" / ("bandx/full" if args.dataset == "full" else args.dataset)
    output = ROOT / "build/profile" / args.dataset
    words = (source / "tests.hex").read_text().splitlines()
    count, remainder = divmod(len(words), 17)
    if remainder or count != (1248 if args.dataset == "full" else 12):
        raise ValueError("Unexpected test image length")
    old = measure(source, output / "original", count, False)
    new = measure(source, output / "reuse", count, True)
    overlapped = measure(source, output / "overlap", count, True, 1)
    fast = measure(source, output / "fast", count, True, 1, 1)
    if count == 12:
        simulate("har_system_tb", cwd=output / "fast", FAST=1)
        simulate("energy_tb", cwd=output / "fast",
                 EXPECTED=8+(int(words[16],16)), PER_RUN=fast[0]["cycles"]+2)
        prepare_selftest(source, output / "selftest")
        simulate("board_selftest_tb", cwd=output / "selftest",
                 SWEEP=int(args.sweep_selftest), timeout=300 if args.sweep_selftest else 60)
    for a, b, c, d in zip(old, new, overlapped, fast):
        if b["cycles"] >= a["cycles"] or a["retired"] - b["retired"] != 110:
            raise AssertionError(f"Firmware regression at window {a['window']}")
        if not (b["cycles"] > c["cycles"] > d["cycles"] and
                b["retired"] == c["retired"] == d["retired"]):
            raise AssertionError(f"Pipeline regression at window {a['window']}")


if __name__ == "__main__":
    main()
