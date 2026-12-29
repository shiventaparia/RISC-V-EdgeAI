"""Build the live ROMs and independent raw-count -> CPU test vectors."""
import argparse
import hashlib
import math
from fractions import Fraction
from zipfile import ZipFile

from har_image import ROOT, fixture, program_words, reference, write_image
from train_har import SAMPLES, TEST, features, np, quant, raw_windows

# ±2 g and ±250 degrees/s, in the units of the training CSVs.
UNIT = np.array([9.80665 / 16384] * 3 + [math.pi / (180 * 131)] * 3)
OFFSET = 1 << 21
LIMIT = (1 << 41) - 1
AFFINE_FRAC = 48
STD_FRAC = 12


def affine_params(mean, std):
    """Exact Q48 (alpha, beta) pairs for the zero-BRAM algebraic quantizer."""
    rows = []
    for i in range(24):
        u = float(UNIT[i % 6])
        mult = 40 if i < 12 else (1 if i < 18 else 39)
        sf = STD_FRAC if 6 <= i < 12 else 0
        alpha = round(
            Fraction(32) * Fraction(u)
            / (Fraction(mult) * Fraction(float(std[i])) * Fraction(1 << sf))
            * (1 << AFFINE_FRAC)
        )
        beta = round(
            -Fraction(32) * Fraction(float(mean[i])) / Fraction(float(std[i]))
            * (1 << AFFINE_FRAC)
        )
        if not (0 <= alpha < (1 << 48)) or not (-(1 << 63) <= beta < (1 << 63)):
            raise ValueError(f"Affine parameter overflow at feature {i}: alpha={alpha}, beta={beta}")
        rows.append((alpha, beta))
    return rows


def check_affine(raw, params, expected):
    x = raw.astype(np.int64)
    total = x.sum(1)
    metrics = np.hstack((
        total,
        SAMPLES * (x * x).sum(1) - total ** 2,
        np.ptp(x, axis=1),
        np.abs(np.diff(x, axis=1)).sum(1),
    ))
    half = 1 << (AFFINE_FRAC - 1)
    mask = (1 << AFFINE_FRAC) - 1
    actual = np.empty_like(expected)
    for i, (alpha, beta) in enumerate(params):
        for k in range(len(metrics)):
            mv = int(metrics[k, i])
            if 6 <= i < 12:
                mv = math.isqrt(mv << (2 * STD_FRAC))
            acc = mv * alpha + beta
            q = acc >> AFFINE_FRAC
            r = acc & mask
            if r > half or (r == half and (q & 1)):
                q += 1
            actual[k, i] = min(max(q, -128), 127)
    np.testing.assert_array_equal(actual, expected)


def threshold(index, code, mean, std):
    """Smallest integer metric whose rounded, biased INT8 value is >= code."""
    if code == 0:
        return 0
    # Treat the saved binary64 constants as exact ratios. A floating-point
    # multiply near an integer cut can otherwise move it by one count.
    boundary = ((Fraction(mean) + Fraction(2*code - 257, 64) * Fraction(std))
                / Fraction(float(UNIT[index % 6])))
    if index < 6:
        edge = SAMPLES * boundary + OFFSET
    elif boundary < 0:
        return 0
    elif index < 12:
        edge = (SAMPLES * boundary) ** 2
    elif index < 18:
        edge = boundary
    else:
        edge = (SAMPLES - 1) * boundary
    # At an exact half-integer, the even code wins.
    first = math.floor(edge) + 1 if code & 1 else math.ceil(edge)
    return min(max(first, 0), LIMIT)


def table(mean, std):
    if (mean.shape != (24,) or std.shape != (24,) or not np.all(np.isfinite(mean))
            or not np.all(np.isfinite(std)) or not np.all(std > 0)):
        raise ValueError("Invalid model normalization")
    cuts = np.array([[threshold(i, code, float(mean[i]), float(std[i]))
                      for code in range(256)] for i in range(24)], dtype=np.int64)
    assert np.all(np.diff(cuts) >= 0)
    return cuts


def check_table(raw, cuts, expected):
    # Python's control check uses the integer metrics implemented by the RTL.
    x = raw.astype(np.int64)
    total = x.sum(1)
    metrics = np.hstack((total + OFFSET, SAMPLES * (x*x).sum(1) - total**2,
                         np.ptp(x, axis=1), np.abs(np.diff(x, axis=1)).sum(1)))
    assert np.all((metrics >= 0) & (metrics < LIMIT))
    actual = np.column_stack([np.searchsorted(c, v, side="right") - 129
                              for c, v in zip(cuts, metrics.T)])
    np.testing.assert_array_equal(actual, expected)
    # Exact ties for negative and positive results, using the range metric.
    assert threshold(12, 126, 8 * UNIT[0], 64 * UNIT[0]) == 3
    assert threshold(12, 127, 4 * UNIT[0], 64 * UNIT[0]) == 2
    assert threshold(12, 128, 0.5 * UNIT[0], 32 * UNIT[0]) == 0
    assert threshold(12, 129, 0.5 * UNIT[0], 32 * UNIT[0]) == 2


def synthetic():
    rng = np.random.default_rng(6050)
    raw = rng.integers(-32768, 32768, (48, SAMPLES, 6), dtype=np.int64)
    for i, level in enumerate((0, 32767, -32768, -1, 1)):
        raw[i] = level
    raw[5, ::2], raw[5, 1::2] = -32768, 32767
    raw[6] = 32767
    raw[6, 0] = -32768
    raw[7] = np.arange(SAMPLES)[:, None] * np.arange(-3, 3)
    raw[8:24] //= 32
    raw[24:36] //= 4
    # Fixed scales independent of the trained dataset.
    mean = np.tile(UNIT, 4) * np.arange(-12, 12) * 300
    std = np.tile(UNIT, 4) * np.linspace(1200, 12000, 24)
    return raw, mean, std, fixture()[0]


def recorded(dataset):
    source = ROOT / "build" / dataset
    archive = ROOT / "build/har/BandX-Activity.zip"
    if hashlib.md5(archive.read_bytes()).hexdigest() != "8018566898d8a1b4c00fd7ca781df898":
        raise ValueError("Expected BandX-Activity v1.0")
    with ZipFile(archive) as z:
        windows, truth = raw_windows(z, TEST)
    with np.load(source / "model.npz") as m:
        mean, std = m["mean"], m["std"]
        layers = [list(zip(m["b"+i].tolist(), m["w"+i].T.tolist())) for i in ("1", "2")]
    counts = windows / UNIT
    raw = np.rint(counts).astype(np.int64)
    error = np.max(np.abs(raw-counts))
    if len(raw) != 1248 or error >= 0.01 or raw.min() < -32768 or raw.max() > 32767:
        raise ValueError("Unexpected sample count, units or scale")
    original = quant((features(windows)-mean)/std, 32)
    expected = quant((features(raw*UNIT)-mean)/std, 32)
    predictions = np.array([reference(row, layers)[2] for row in expected.tolist()])
    before = np.array([reference(row, layers)[2] for row in original.tolist()])
    print(f"Raw reconstruction max error {error:.7f} counts, "
          f"{np.count_nonzero(original != expected)} changed feature bytes, "
          f"{np.count_nonzero(before != predictions)} changed predictions, "
          f"{sum(predictions == truth)}/{len(raw)} correct")
    np.testing.assert_array_equal(original, expected)
    np.testing.assert_array_equal(before, predictions)
    return raw, mean, std, layers


def prepare(dataset):
    out = ROOT / "build/live" / dataset
    raw, mean, std, layers = synthetic() if dataset == "fixture" else recorded(dataset)
    expected = quant((features(raw*UNIT)-mean)/std, 32)
    cuts = table(mean, std)
    check_table(raw, cuts, expected)
    params = affine_params(mean, std)
    check_affine(raw, params, expected)
    write_image(out, layers, expected.tolist())
    if dataset != "fixture":
        prior = ROOT / "build" / dataset / "full/tests.hex"
        if (out / "tests.hex").read_text().split() != prior.read_text().split():
            raise ValueError("Raw live reference differs from the original full replay")
    # Live hardware starts with an empty scratch region, never a test input.
    data = (out / "data.hex").read_text().splitlines()
    (out / "data.hex").write_text("00000000\n"*17 + "\n".join(data[17:])+"\n", encoding="ascii")
    (out / "program.hex").write_text("".join(f"{v:08x}\n" for v in program_words(reuse=True)),
                                     encoding="ascii")
    (out / "cuts.hex").write_text("".join(f"{v:011x}\n" for v in cuts.flat), encoding="ascii")
    (out / "params.hex").write_text(
        "".join(f"{a & ((1<<48)-1):012x}{b & ((1<<64)-1):016x}\n" for a, b in params),
        encoding="ascii",
    )
    with (out / "raw.hex").open("w", encoding="ascii") as f:
        for row in raw.reshape(-1, 6):
            f.write("".join(f"{v & 65535:04x}" for v in reversed(row))+"\n")
    print(f"Checked {len(raw)*24} quantized features against NumPy", flush=True)
    return out, len(raw)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("dataset", choices=["fixture", "bandx", "stairs"])
    parser.add_argument("--simulate", action="store_true")
    parser.add_argument("--nominal", action="store_true",
                        help="Also simulate startup and two polls at hardware clock ratios")
    args = parser.parse_args()
    directory, count = prepare(args.dataset)
    if args.simulate or args.nominal:
        from regress import simulate
        for use_rom in (0, 1):
            simulate("imu_features_tb", cwd=directory, VECTORS=count,
                     USE_CUT_ROM=use_rom, timeout=600)
        simulate("live_classifier_tb", cwd=directory, VECTORS=count,
                 USE_CUT_ROM=0, timeout=600)
        simulate("live_system_tb", cwd=directory, VECTORS=count, timeout=600)
        if args.nominal:
            simulate("live_system_tb", cwd=directory, VECTORS=count, NOMINAL=1, timeout=1200)
