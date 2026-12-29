"""Render project figures from measured CSV and Vivado reports, no plot dependencies."""
import csv
import json
import math
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD, DOCS = ROOT / "build", ROOT / "docs"
MEDIA = DOCS/"media"


def svg(name, height, items):
    MEDIA.mkdir(exist_ok=True)
    header = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 {height}" '
              f'width="1000" height="{height}" font-family="Segoe UI,Arial,sans-serif" fill="#17324b">')
    (MEDIA/name).write_text("\n".join([header,'<rect width="100%" height="100%" fill="#f5f8fb"/>',
                                      *items,"</svg>"])+"\n",encoding="utf8")


def label(x,y,s,size=16,anchor="start",color="#17324b"):
    return f'<text x="{x}" y="{y}" font-size="{size}" text-anchor="{anchor}" fill="{color}">{s}</text>'


def line(x,y,u,v):
    return f'<path d="M{x} {y}L{u} {v}" stroke="#c7d5e0"/>'


def area():
    data = {}
    for name in ("scalar","mul8","dot2","dot4","dot4acc"):
        out = BUILD/("impl-"+name)
        report = (out/"utilization.rpt").read_text()
        timing = (out/"timing.rpt").read_text()
        usage = [int(re.search(r"\| "+key+r" +\| +(\d+)",report)[1])
                 for key in ("Slice LUTs","Slice Registers","DSPs")]
        slack = re.findall(r"Slack \(MET\)\s*:\s+([.\d]+)ns",timing)
        assert "unconstrained_internal_endpoints (0)" in timing and len(slack)>=2
        setup,hold = map(float,slack[:2])
        source = "scalar_min" if name=="scalar" else name
        stats = json.loads((BUILD/"comparison/full"/source/"summary.json").read_text())
        data[name] = dict(luts=usage[0],ff=usage[1],dsp=usage[2],setup_ns=setup,hold_ns=hold,
                          estimated_mhz=round(1000/(10-setup),2),**stats)
    assert data["scalar"]["cycles"]==json.loads((BUILD/"comparison/full/scalar/summary.json").read_text())["cycles"]
    (DOCS/"evaluation.json").write_text(json.dumps(data,indent=2)+"\n")
    items=[label(32,40,"Full classifier latency versus routed CPU area",26),
           label(32,69,"1,248 inputs  /  mean simulated cycles (log scale)  /  DSP counts shown separately",16)]
    def X(luts): return round(105+7*(luts-960))
    def Y(cycles): return round(440-200*math.log10(cycles/1000))
    for v in (1000,2000,4000,8000,16000,32000):
        items.extend([line(105,Y(v),920,Y(v)),label(92,Y(v)+5,f"{v:,}",15,"end")])
    for v in range(960,1071,20):
        items.extend([line(X(v),105,X(v),456),label(X(v),481,str(v),15,"middle")])
    items.append(label(505,513,"Slice LUTs  /  xc7z020, out of context",17,"middle"))
    for name,title in zip(data,["RV32I","MUL8","DOT2","DOT4","DOT4ACC"]):
        r=data[name]
        x,y=X(r["luts"]),Y(r["cycles"])
        color="#995311" if name=="dot4acc" else "#00685d"
        items.append(f'<circle cx="{x}" cy="{y}" r="8" fill="{color}"/>')
        anchor="end" if name in ("mul8","dot4acc") else "start"
        dx=-14 if anchor=="end" else 14
        items.append(label(x+dx,y-5,title+" · "+str(r["dsp"])+" DSP",17,anchor,color))
        items.append(label(x+dx,y+15,f'{r["cycles"]:,.0f} cycles',15,anchor))
    svg("area.svg",535,items)


def waveform():
    items=[label(30,37,"Clock stretching: the first bit was already late",25),
           label(30,65,"Pin trace from Icarus  /  time relative to the start of stretch  /  ns",16)]
    for k,(title,path) in enumerate([("Old slave timing","late.csv"),("Corrected slave timing","stretch.csv")]):
        with (BUILD/"live/fixture"/path).open() as f:
            samples = {int(row["ns"]):row for row in csv.DictReader(f)}
        top=113+k*235
        items.append(label(30,top,title,19))
        def x(t): return round(178+0.39*t,2)
        for t in (0,344,749,1149,1549,1949):
            items.extend([line(x(t),top+12,x(t),top+165),label(x(t),top+187,str(t),14,"middle")])
        for j,(signal,title) in enumerate([("scl","SCL"),("sda","SDA"),("master_low","CPU pulls low"),("slave_low","IMU pulls low")]):
            y=top+35+40*j
            items.append(label(30,y+5,title,15))
            d = f"M178 {y-20*int(samples[0][signal])}"
            for t,r in samples.items():
                d += f' H{x(t)} V{y-20*int(r[signal])}'
            color="#00685d" if k else "#ac4b20"
            items.append(f'<path d="{d} H{x(1949)}" fill="none" stroke="{color}" stroke-width="2.6"/>')
    svg("stretch.svg",566,items)


if __name__ == "__main__":
    area()
    waveform()
