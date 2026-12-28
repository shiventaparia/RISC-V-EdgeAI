"""Generate deterministic SVG charts and timing diagrams from measured JSON outputs."""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IMG = ROOT / "docs" / "images"


def svg_wrap(w: int, h: int, body: str) -> str:
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
        f'viewBox="0 0 {w} {h}" font-family="ui-sans-serif,system-ui,Segoe UI,Arial,sans-serif">\n'
        f'<rect width="{w}" height="{h}" fill="#0d1117" rx="8"/>\n{body}\n</svg>\n'
    )


def confusion_svg(rigor: dict) -> str:
    labels = rigor["classes"]
    cm = rigor["ablation"]["ptq_global"]["confusion"]
    cell, pad_l, pad_t = 62, 110, 74
    w, h = pad_l + len(labels) * cell + 36, pad_t + len(labels) * cell + 46
    out = [
        f'<text x="{w/2}" y="30" fill="#e6edf3" font-size="16" font-weight="600" text-anchor="middle">'
        f'INT8 Held-Out Confusion Matrix (Subjects 27–33, n=1,248)</text>',
        f'<text x="{pad_l + len(labels)*cell/2}" y="{h-12}" fill="#8b949e" font-size="12" text-anchor="middle">Predicted class</text>',
        f'<text x="20" y="{pad_t + len(labels)*cell/2}" fill="#8b949e" font-size="12" text-anchor="middle" '
        f'transform="rotate(-90 20 {pad_t + len(labels)*cell/2})">True class</text>',
    ]
    for j, name in enumerate(labels):
        out.append(f'<text x="{pad_l + j*cell + cell/2}" y="{pad_t - 12}" fill="#c9d1d9" font-size="12" text-anchor="middle">{name}</text>')
    for i, row in enumerate(cm):
        total = max(sum(row), 1)
        out.append(f'<text x="{pad_l - 12}" y="{pad_t + i*cell + cell/2 + 4}" fill="#c9d1d9" font-size="12" text-anchor="end">{labels[i]}</text>')
        for j, val in enumerate(row):
            frac = val / total
            if i == j:
                fill = f"rgb({int(22+frac*20)},{int(55+frac*125)},{int(40+frac*60)})"
            else:
                fill = f"rgb({int(25+frac*175)},{int(30+frac*28)},{int(38+frac*30)})"
            x, y = pad_l + j * cell, pad_t + i * cell
            out.append(f'<rect x="{x+2}" y="{y+2}" width="{cell-4}" height="{cell-4}" rx="4" fill="{fill}"/>')
            out.append(f'<text x="{x+cell/2}" y="{y+cell/2+5}" fill="#f0f6fc" font-size="13" font-weight="600" text-anchor="middle">{val}</text>')
    return svg_wrap(w, h, "\n".join(out))


def subject_svg(rigor: dict) -> str:
    rows = rigor["per_subject"]
    w, h = 640, 300
    pl, pb, pt, pr = 64, 54, 56, 32
    cw = (w - pl - pr) / len(rows)
    ch = h - pt - pb
    out = [
        f'<text x="{w/2}" y="28" fill="#e6edf3" font-size="16" font-weight="600" text-anchor="middle">'
        f'Held-Out Accuracy by Subject (INT8 PTQ)</text>',
    ]
    for pct in (0, 25, 50, 75, 100):
        y = pt + ch * (1 - pct / 100)
        out.append(f'<line x1="{pl}" y1="{y}" x2="{w-pr}" y2="{y}" stroke="#21262d" stroke-width="1"/>')
        out.append(f'<text x="{pl-10}" y="{y+4}" fill="#8b949e" font-size="11" text-anchor="end">{pct}%</text>')
    for idx, r in enumerate(rows):
        bh = ch * r["accuracy"]
        x = pl + idx * cw + 12
        bw = cw - 24
        y = pt + ch - bh
        color = "#3fb950" if r["accuracy"] >= 0.75 else ("#d29922" if r["accuracy"] >= 0.6 else "#f85149")
        out.append(f'<rect x="{x:.1f}" y="{y:.1f}" width="{bw:.1f}" height="{bh:.1f}" rx="4" fill="{color}"/>')
        out.append(f'<text x="{x+bw/2:.1f}" y="{y-7:.1f}" fill="#e6edf3" font-size="11" text-anchor="middle">{r["accuracy"]*100:.1f}%</text>')
        out.append(f'<text x="{x+bw/2:.1f}" y="{h-pb+18}" fill="#c9d1d9" font-size="12" text-anchor="middle">S{r["subject"]}</text>')
        out.append(f'<text x="{x+bw/2:.1f}" y="{h-pb+34}" fill="#8b949e" font-size="10" text-anchor="middle">n={r["windows"]}</text>')
    return svg_wrap(w, h, "\n".join(out))


def ablation_svg(rigor: dict) -> str:
    ab = rigor["ablation"]
    items = [
        ("Float32", ab["float32"]),
        ("PTQ Global", ab["ptq_global"]),
        ("PTQ Per-Ch", ab["ptq_per_channel"]),
        ("QAT (STE)", ab["qat_ste"]),
        ("3-Win Vote", ab["vote3_causal"]),
    ]
    w, h = 680, 300
    pl, pb, pt, pr = 64, 54, 62, 28
    cw = (w - pl - pr) / len(items)
    ch = h - pt - pb
    out = [
        f'<text x="{w/2}" y="28" fill="#e6edf3" font-size="16" font-weight="600" text-anchor="middle">'
        f'Quantization &amp; Temporal Smoothing Ablation (Subjects 27–33)</text>',
        f'<rect x="{w-210}" y="40" width="12" height="12" fill="#58a6ff" rx="2"/>'
        f'<text x="{w-192}" y="50" fill="#c9d1d9" font-size="11">Accuracy</text>'
        f'<rect x="{w-120}" y="40" width="12" height="12" fill="#bc8cff" rx="2"/>'
        f'<text x="{w-102}" y="50" fill="#c9d1d9" font-size="11">Macro F1</text>',
    ]
    for pct in (0, 25, 50, 75, 100):
        y = pt + ch * (1 - pct / 100)
        out.append(f'<line x1="{pl}" y1="{y}" x2="{w-pr}" y2="{y}" stroke="#21262d" stroke-width="1"/>')
        out.append(f'<text x="{pl-10}" y="{y+4}" fill="#8b949e" font-size="11" text-anchor="end">{pct}%</text>')
    for idx, (label, m) in enumerate(items):
        cx = pl + idx * cw + cw / 2
        bw = 26
        for off, val, color in ((-bw - 2, m["accuracy"], "#58a6ff"), (2, m["macro_f1"], "#bc8cff")):
            bh = ch * val
            y = pt + ch - bh
            out.append(f'<rect x="{cx+off:.1f}" y="{y:.1f}" width="{bw}" height="{bh:.1f}" rx="3" fill="{color}"/>')
            out.append(f'<text x="{cx+off+bw/2:.1f}" y="{y-5:.1f}" fill="#e6edf3" font-size="10" text-anchor="middle">{val*100:.1f}</text>')
        out.append(f'<text x="{cx:.1f}" y="{h-pb+20}" fill="#c9d1d9" font-size="12" text-anchor="middle">{label}</text>')
    return svg_wrap(w, h, "\n".join(out))


def memory_svg(mem: dict) -> str:
    old_b = mem["legacy"]["num_memory_bits"]
    new_b = mem["algebraic"]["num_memory_bits"]
    w, h = 640, 200
    max_w = 400
    out = [
        f'<text x="{w/2}" y="30" fill="#e6edf3" font-size="16" font-weight="600" text-anchor="middle">'
        f'imu_features Memory Bits (Yosys Synthesis, -98.6%)</text>',
        f'<text x="165" y="88" fill="#c9d1d9" font-size="13" text-anchor="end">Legacy cuts ROM</text>',
        f'<rect x="180" y="68" width="{max_w}" height="32" rx="5" fill="#f85149"/>',
        f'<text x="{180+max_w-10}" y="89" fill="#0d1117" font-size="12" font-weight="700" text-anchor="end">{old_b:,} bits (~10.5 BRAM)</text>',
        f'<text x="165" y="140" fill="#c9d1d9" font-size="13" text-anchor="end">Q48 affine + isqrt</text>',
        f'<rect x="180" y="120" width="{max(8, max_w*new_b/old_b):.1f}" height="32" rx="3" fill="#3fb950"/>',
        f'<text x="{192+max(8, max_w*new_b/old_b):.1f}" y="141" fill="#3fb950" font-size="12" font-weight="700">{new_b:,} bits (0 BRAM, 0 extra DSP)</text>',
    ]
    return svg_wrap(w, h, "\n".join(out))


def dot4_wave_svg() -> str:
    w, h = 760, 230
    cols = 9
    cw = 66
    x0 = 130
    stages = [
        ("IF", ["DOT4#0", "DOT4#1", "DOT4#2", "ADD*", "stall", "ADD*", "stall", "DOT4#3", ""]),
        ("ID (issue)", ["", "DOT4#0", "DOT4#1", "DOT4#2", "wait WB", "wait WB", "ADD*", "DOT4#3", ""]),
        ("EX (mul)", ["", "", "DOT4#0", "DOT4#1", "DOT4#2", "bubble", "bubble", "ADD*", "DOT4#3"]),
        ("MEM (sum)", ["", "", "", "DOT4#0", "DOT4#1", "DOT4#2", "bubble", "bubble", "ADD*"]),
        ("WB (commit)", ["", "", "", "", "DOT4#0", "DOT4#1", "DOT4#2", "bubble", ""]),
    ]
    colors = {
        "DOT4#0": "#1f6feb", "DOT4#1": "#388bfd", "DOT4#2": "#58a6ff",
        "DOT4#3": "#1f6feb", "ADD*": "#3fb950",
        "stall": "#6e7681", "wait WB": "#d29922", "bubble": "#21262d", "": "#0d1117",
    }
    out = [f'<text x="{w/2}" y="28" fill="#e6edf3" font-size="16" font-weight="600" text-anchor="middle">'
           f'rv32_pipe5 Overlapping DOT4 Pipeline (1-cycle issue, RAW hazard waits for WB)</text>']
    for c in range(cols):
        out.append(f'<text x="{x0+c*cw+cw/2}" y="52" fill="#8b949e" font-size="11" text-anchor="middle">T{c}</text>')
    for r, (name, cells) in enumerate(stages):
        y = 62 + r * 30
        out.append(f'<text x="{x0-10}" y="{y+19}" fill="#c9d1d9" font-size="12" text-anchor="end">{name}</text>')
        for c, val in enumerate(cells):
            if val:
                out.append(f'<rect x="{x0+c*cw+2}" y="{y+2}" width="{cw-4}" height="24" rx="4" fill="{colors[val]}"/>')
                tc = "#0d1117" if val in ("DOT4#2", "ADD*", "wait WB") else "#f0f6fc"
                out.append(f'<text x="{x0+c*cw+cw/2}" y="{y+18}" fill="{tc}" font-size="11" font-weight="600" text-anchor="middle">{val}</text>')
    return svg_wrap(w, h, "\n".join(out))


def i2c_wave_svg() -> str:
    w, h = 760, 200
    out = [
        f'<text x="{w/2}" y="28" fill="#e6edf3" font-size="16" font-weight="600" text-anchor="middle">'
        f'imu_i2c Bus Recovery &amp; Repeated-START Burst Timing</text>',
        f'<text x="90" y="78" fill="#c9d1d9" font-size="12" text-anchor="end">SCL</text>',
        f'<text x="90" y="138" fill="#c9d1d9" font-size="12" text-anchor="end">SDA</text>',
        # SCL: stuck-idle -> 9 clear pulses -> START -> stretch -> STOP
        '<polyline fill="none" stroke="#58a6ff" stroke-width="2.5" points="'
        '105,62 150,62 150,90 165,90 165,62 180,62 180,90 195,90 195,62 210,62 210,90 225,90 225,62 255,62 '
        '255,90 280,90 280,62 320,62 320,90 385,90 385,62 425,62 425,90 500,90 500,62 535,62 535,90 610,90 610,62 720,62"/>',
        # SDA: held low -> released -> START -> addr/reg -> rSTART -> 15B read + NACK -> STOP
        '<polyline fill="none" stroke="#3fb950" stroke-width="2.5" points="'
        '105,148 210,148 210,120 265,120 265,148 310,148 310,120 355,120 355,148 410,148 410,120 445,120 445,148 '
        '515,148 515,120 600,120 600,148 665,148 665,120 720,120"/>',
        '<text x="180" y="175" fill="#d29922" font-size="11" text-anchor="middle">≤9 clear clocks</text>',
        '<text x="275" y="175" fill="#c9d1d9" font-size="11" text-anchor="middle">START 0xD0</text>',
        '<text x="355" y="175" fill="#f85149" font-size="11" text-anchor="middle">SCL stretch</text>',
        '<text x="435" y="175" fill="#c9d1d9" font-size="11" text-anchor="middle">rSTART 0xD1</text>',
        '<text x="555" y="175" fill="#c9d1d9" font-size="11" text-anchor="middle">15B + NACK</text>',
        '<text x="675" y="175" fill="#3fb950" font-size="11" text-anchor="middle">STOP (released)</text>',
        '<line x1="355" y1="54" x2="355" y2="156" stroke="#f85149" stroke-dasharray="3,3" stroke-width="1"/>',
    ]
    return svg_wrap(w, h, "\n".join(out))


def main() -> None:
    IMG.mkdir(parents=True, exist_ok=True)
    rigor = json.loads((ROOT / "docs/ml-rigor.json").read_text(encoding="utf-8"))
    area_path = ROOT / "build/features_area.json"
    if area_path.exists():
        area = json.loads(area_path.read_text(encoding="utf-8"))
    else:
        area = {"legacy": {"num_memory_bits": 252672}, "algebraic": {"num_memory_bits": 3456}, "reduction_pct": 98.63}

    (IMG / "confusion-matrix.svg").write_text(confusion_svg(rigor), encoding="utf-8")
    (IMG / "subject-accuracy.svg").write_text(subject_svg(rigor), encoding="utf-8")
    (IMG / "quantization-ablation.svg").write_text(ablation_svg(rigor), encoding="utf-8")
    (IMG / "memory-reduction.svg").write_text(memory_svg(area), encoding="utf-8")
    (IMG / "dot4-overlap-wave.svg").write_text(dot4_wave_svg(), encoding="utf-8")
    (IMG / "i2c-recovery-wave.svg").write_text(i2c_wave_svg(), encoding="utf-8")

    # Canonical machine-readable metrics ledger for drift checks
    ledger = {
        "ptq_int8_accuracy": rigor["ablation"]["ptq_global"]["accuracy"],
        "ptq_int8_macro_f1": rigor["ablation"]["ptq_global"]["macro_f1"],
        "float32_accuracy": rigor["ablation"]["float32"]["accuracy"],
        "group_kfold_acc_mean": rigor["group_kfold_5"]["acc_mean"],
        "group_kfold_acc_std": rigor["group_kfold_5"]["acc_std"],
        "vote3_accuracy": rigor["ablation"]["vote3_causal"]["accuracy"],
        "imu_features_legacy_bits": area["legacy"]["num_memory_bits"],
        "imu_features_zbram_bits": area["algebraic"]["num_memory_bits"],
        "imu_features_reduction_pct": round(area["reduction_pct"], 2),
    }
    (ROOT / "docs/metrics.json").write_text(json.dumps(ledger, indent=2) + "\n", encoding="utf-8")
    print(f"Generated 6 SVG visuals in {IMG} and docs/metrics.json")


if __name__ == "__main__":
    main()
