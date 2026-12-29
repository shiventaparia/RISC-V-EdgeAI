"""Train on BandX-Activity v1 raw IMU data. Only the public ZIP is read."""
import argparse
import csv
import hashlib
import io
import json
import os
from pathlib import Path
from zipfile import ZipFile

os.environ["OPENBLAS_NUM_THREADS"] = "1"
import numpy as np
from har_image import ROOT, SHIFT, reference, write_image

LABELS = ("Wa", "J", "T", "Wr", "U", "D")
SAMPLES = 40
TRAIN = range(1, 27)
TEST = range(27, 34)


def features(windows):
    # 40 consecutive rows by 6 axes, in the raw CSV units.
    return np.concatenate([windows.mean(1), windows.std(1), np.ptp(windows, axis=1),
                           np.abs(np.diff(windows, axis=1)).mean(1)], axis=1)


def raw_windows(archive, people):
    windows, labels = [], []
    for user in people:
        chunk, previous, activity = [], None, None
        with archive.open(f"BandX-Data/raw_data/user{user}.csv") as source:
            rows = csv.reader(io.TextIOWrapper(source, encoding="utf-8-sig"))
            if next(rows) != "time label ax ay az gx gy gz".split():
                raise ValueError(f"Unexpected schema in user{user}.csv")
            for t, label, *axes in rows:
                if label == "C":  # Cycling appears for only one subject.
                    chunk, activity = [], None
                    continue
                time = float(t)
                if time < 1e11:  # seconds rather than milliseconds
                    time *= 1000
                if activity != label or not 0 < time - previous <= 200:
                    chunk = []
                previous, activity = time, label
                chunk.append(list(map(float, axes)))
                if len(chunk) == SAMPLES:
                    windows.append(chunk)
                    labels.append(LABELS.index(label))
                    chunk = []
    return np.asarray(windows), np.array(labels)


def dataset(archive, people):
    windows, labels = raw_windows(archive, people)
    x = features(windows)
    if x.shape != (len(labels), 24) or not np.isfinite(x).all():
        raise ValueError("Malformed IMU samples")
    return x, labels


def train(x, y, stair_weight=1.0, *, seed=6050):
    rng = np.random.default_rng(seed)
    params = [rng.normal(0, 0.25, (24, 16)), np.zeros(16),
              rng.normal(0, 0.25, (16, len(LABELS))), np.zeros(len(LABELS))]
    first = [np.zeros_like(p) for p in params]
    second = [np.zeros_like(p) for p in params]
    w1, b1, w2, b2 = params
    step = 0
    for _ in range(40):
        order = rng.permutation(len(y))
        for start in range(0, len(y), 128):
            idx = order[start:start+128]
            u = x[idx]
            h = np.maximum(u @ w1 + b1, 0)
            scores = h @ w2 + b2
            prob = np.exp(scores - scores.max(axis=1, keepdims=True))
            grad = prob / prob.sum(axis=1, keepdims=True)
            grad[np.arange(len(idx)), y[idx]] -= 1
            if stair_weight != 1.0:
                grad *= np.where(y[idx] >= 4, stair_weight, 1.0)[:, None]
            grad /= len(idx)
            dh = (grad @ w2.T) * (h > 0)
            grads = [u.T @ dh, dh.sum(0), h.T @ grad, grad.sum(0)]
            step += 1
            for p, g, m, v in zip(params, grads, first, second):
                m *= 0.9
                m += 0.1 * g
                v *= 0.999
                v += 0.001 * g**2
                p -= 0.003 * (m/(1-0.9**step)) / (np.sqrt(v/(1-0.999**step)) + 1e-8)
    return params


def quant(x, scale):
    return np.clip(np.rint(x * scale), -128, 127).astype(np.int32)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("zip", type=Path)
    parser.add_argument("--out", type=Path, default=ROOT / "build/bandx")
    args = parser.parse_args()
    # Verify the archive against the checksum published by Zenodo.
    if hashlib.md5(args.zip.read_bytes()).hexdigest() != "8018566898d8a1b4c00fd7ca781df898":
        raise ValueError("Expected BandX-Activity v1.0 from Zenodo record 14543551")
    with ZipFile(args.zip) as archive:
        x, y = dataset(archive, TRAIN)
        test, truth = dataset(archive, TEST)
    mean, std = x.mean(0), np.maximum(x.std(0), 1e-8)
    x, test = (x - mean) / std, (test - mean) / std
    w1, b1, w2, b2 = train(x, y)
    fp = (np.maximum(test @ w1 + b1, 0) @ w2 + b2).argmax(1)

    # First accumulator scale 32*64, then shift by 7 for a hidden scale of 16.
    qx = quant(test, 32)
    q1, q2 = quant(w1, 64), quant(w2, 64)
    bias1 = np.rint(b1 * 2048).astype(np.int32)
    bias2 = np.rint(b2 * 1024).astype(np.int32)
    hidden = np.clip((qx @ q1 + bias1) >> SHIFT, 0, 127)
    scores = hidden @ q2 + bias2
    pred = scores.argmax(1)
    layers = [list(zip(bias1.tolist(), q1.T.tolist())), list(zip(bias2.tolist(), q2.T.tolist()))]
    for i, vector in enumerate(qx.tolist()):
        if reference(vector, layers) != (hidden[i].tolist(), scores[i].tolist(), int(pred[i])):
            raise AssertionError(f"integer reference mismatch at {i}")

    cm = np.zeros((len(LABELS), len(LABELS)), dtype=int)
    np.add.at(cm, (truth, pred), 1)
    report = dict(train_ids=list(TRAIN), test_ids=list(TEST), train_windows=len(y),
                  test_windows=len(truth), classes=LABELS, float_correct=int(sum(fp == truth)),
                  int8_correct=int(sum(pred == truth)), int8_confusion=cm.tolist(),
                  macro_f1=float(np.mean(2*np.diag(cm)/(cm.sum(0)+cm.sum(1)))),
                  numpy=np.__version__)
    print(json.dumps(report, indent=2))
    # Fixed selection by true class, independent of prediction correctness.
    selected = [i for k in range(len(LABELS)) for i in np.flatnonzero(truth == k)[:2]]
    if len(selected) != 12:
        raise ValueError("Insufficient test samples")
    write_image(args.out, layers, qx[selected].tolist())
    write_image(args.out / "full", layers, qx.tolist())
    (args.out / "results.json").write_text(json.dumps(report, indent=2)+"\n", encoding="utf8")
    np.savez(args.out / "model.npz", mean=mean, std=std, w1=q1, w2=q2,
             b1=bias1, b2=bias2, labels=LABELS)


if __name__ == "__main__":
    main()
