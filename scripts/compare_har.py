"""Full classifier comparison. Use Verilator for the large software multiply run."""
import argparse
import csv
import json
import shutil
from statistics import mean
from har_image import ROOT, program
from regress import run, simulate, RTL

MODES = {"scalar": (4,0,0), "mul8": (1,0,480), "dot2": (2,0,240),
         "dot4": (4,0,120), "dot4acc": (4,1,120), "scalar_min": (0,0,0)}


def measure(dataset, mode, verilator):
    source = ROOT / "build" / ("bandx/full" if dataset=="full" else dataset)
    out = ROOT / "build/comparison" / dataset / mode
    out.mkdir(parents=True, exist_ok=True)
    for name in ("tests.hex","data.hex"):
        shutil.copyfile(source/name, out/name)
    count = len((out/"tests.hex").read_text().splitlines())//17
    if count != (1248 if dataset=="full" else 12):
        raise ValueError("unexpected sample count")
    kernel = "scalar" if mode=="scalar_min" else mode
    code = program(reuse=True, kernel=kernel)
    assert len(code) <= 256
    (out/"program.hex").write_text("".join(f"{w:08x}\n" for w in code+[0x100073]*(256-len(code))))
    lanes, acc, dots = MODES[mode]
    params = dict(VECTORS=count, OVERLAP_DOT4=1, FAST_FETCH=1, ROM_BITS=8,
                  DOT_LANES=lanes, DOT_ACC=acc, EXPECT_DOTS=dots)
    if verilator:
        run("verilator", "--binary", "--timing", "-j", "3", "-Wno-fatal",
            "--top-module", "replay_profile_tb", "--Mdir", str(out/"obj"),
            *[f"-G{k}={v}" for k,v in params.items()], *RTL, "tb/replay_profile_tb.sv",
            timeout=600)
        run(out/"obj/Vreplay_profile_tb",cwd=out, timeout=600)
    else:
        simulate("replay_profile_tb",cwd=out,timeout=600,**params)
    with (out/"profile.csv").open() as f:
        rows = [{k:int(v) for k,v in r.items()} for r in csv.DictReader(f)]
    assert [r["window"] for r in rows] == list(range(count))
    for r in rows:
        assert (r["inputs"],r["bias"],r["weights"],r["loads"],r["stores"]) == (10,22,120,152,23)
        assert r["dependency"] == sum(r[k] for k in ("dot_dep","load_dep","sum_dep","other_dep"))
    stats = {k:mean(r[k] for r in rows) for k in rows[0] if k!="window"}
    stats.update(total=sum(r["cycles"] for r in rows), windows=count, instructions=len(code))
    print(mode,stats,flush=True)
    (out/"summary.json").write_text(json.dumps(stats,indent=2)+"\n")
    return rows


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("dataset", choices=["fixture","bandx","full"])
    p.add_argument("--mode", choices=MODES)
    p.add_argument("--verilator",action="store_true")
    args = p.parse_args()
    results = {m: measure(args.dataset,m,args.verilator)
               for m in ([args.mode] if args.mode else MODES)}
    if not args.mode:
        assert results["scalar"] == results["scalar_min"]
        for rows in zip(*results.values()):
            assert all(a["cycles"] > b["cycles"] for a,b in zip(rows[:4],rows[1:5]))
