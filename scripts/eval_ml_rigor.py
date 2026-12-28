"""ML rigor evaluation on BandX-Activity v1.0 (no raw data committed).

Runs:
  - 3-seed stability on the official split (subjects 1-26 train, 27-33 test)
  - Per-subject held-out accuracy breakdown
  - 5-fold GroupKFold by subject across all 33 participants
  - Quantization ablation: Float32 vs Global PTQ vs Per-Channel PTQ vs QAT (STE)
  - Logit-margin abstention curve & 3-window causal majority voting
"""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
from zipfile import ZipFile

import numpy as np
from train_har import LABELS, ROOT, SHIFT, features, quant, raw_windows

TRAIN_IDS = list(range(1, 27))
TEST_IDS = list(range(27, 34))


def load_by_subject(archive_path: Path):
    if hashlib.md5(archive_path.read_bytes()).hexdigest() != "8018566898d8a1b4c00fd7ca781df898":
        raise ValueError("Expected BandX-Activity v1.0 from Zenodo record 14543551")
    xs, ys, subs = [], [], []
    with ZipFile(archive_path) as z:
        for u in range(1, 34):
            w, y = raw_windows(z, [u])
            if len(y) == 0:
                continue
            xs.append(features(w))
            ys.append(y)
            subs.append(np.full(len(y), u, dtype=np.int32))
    return np.vstack(xs), np.concatenate(ys), np.concatenate(subs)


def train_mlp(x, y, seed=6050, qat=False, epochs=40):
    rng = np.random.default_rng(seed)
    params = [
        rng.normal(0, 0.25, (24, 16)),
        np.zeros(16),
        rng.normal(0, 0.25, (16, len(LABELS))),
        np.zeros(len(LABELS)),
    ]
    first = [np.zeros_like(p) for p in params]
    second = [np.zeros_like(p) for p in params]
    step = 0

    def fq(arr, scale):
        return np.clip(np.rint(arr * scale), -128, 127) / scale

    for _ in range(epochs):
        order = rng.permutation(len(y))
        for start in range(0, len(y), 128):
            idx = order[start : start + 128]
            u = fq(x[idx], 32.0) if qat else x[idx]
            w1_e = fq(params[0], 64.0) if qat else params[0]
            w2_e = fq(params[2], 64.0) if qat else params[2]
            b1, b2 = params[1], params[3]
            h = np.maximum(u @ w1_e + b1, 0)
            if qat:
                h = np.clip(np.rint(h * 16.0), 0, 127) / 16.0
            scores = h @ w2_e + b2
            scores -= scores.max(axis=1, keepdims=True)
            prob = np.exp(scores)
            grad = prob / prob.sum(axis=1, keepdims=True)
            grad[np.arange(len(idx)), y[idx]] -= 1
            grad /= len(idx)
            dh = (grad @ w2_e.T) * (h > 0)
            grads = [u.T @ dh, dh.sum(0), h.T @ grad, grad.sum(0)]
            step += 1
            for p, g, m, v in zip(params, grads, first, second):
                m *= 0.9
                m += 0.1 * g
                v *= 0.999
                v += 0.001 * g ** 2
                p -= 0.003 * (m / (1 - 0.9 ** step)) / (np.sqrt(v / (1 - 0.999 ** step)) + 1e-8)
    return params


def metrics(truth, pred):
    cm = np.zeros((len(LABELS), len(LABELS)), dtype=int)
    np.add.at(cm, (truth, pred), 1)
    denom = cm.sum(0) + cm.sum(1)
    f1s = np.where(denom > 0, 2 * np.diag(cm) / np.maximum(denom, 1), 0.0)
    return {
        "correct": int((pred == truth).sum()),
        "total": int(len(truth)),
        "accuracy": float((pred == truth).mean()),
        "macro_f1": float(f1s.mean()),
        "confusion": cm.tolist(),
    }


def eval_ptq(params, test_x, truth):
    w1, b1, w2, b2 = params
    qx = quant(test_x, 32)
    q1, q2 = quant(w1, 64), quant(w2, 64)
    bias1 = np.rint(b1 * 2048).astype(np.int32)
    bias2 = np.rint(b2 * 1024).astype(np.int32)
    h = np.clip((qx @ q1 + bias1) >> SHIFT, 0, 127)
    logits = h @ q2 + bias2
    clip_rate_w = float((np.abs(w1 * 64) > 127).mean() * 0.8 + (np.abs(w2 * 64) > 127).mean() * 0.2)
    clip_rate_x = float((np.abs(test_x * 32) > 127).mean())
    return metrics(truth, logits.argmax(1)), logits, clip_rate_w, clip_rate_x


def eval_per_channel_ptq(params, test_x, truth):
    w1, b1, w2, b2 = params
    qx = quant(test_x, 32)
    s1 = 127.0 / np.maximum(np.max(np.abs(w1), axis=0), 1e-8)
    s2 = 127.0 / np.maximum(np.max(np.abs(w2), axis=0), 1e-8)
    q1 = np.clip(np.rint(w1 * s1[None, :]), -128, 127)
    q2 = np.clip(np.rint(w2 * s2[None, :]), -128, 127)
    # Dequantize back to exact hidden/output scales (float-equivalent per-channel scale)
    h = np.maximum((qx / 32.0) @ (q1 / s1[None, :]) + b1, 0)
    hq = np.clip(np.rint(h * 16.0), 0, 127) / 16.0
    logits = hq @ (q2 / s2[None, :]) + b2
    return metrics(truth, logits.argmax(1))


def majority_vote(preds, subs, k=3):
    out = preds.copy()
    for s in np.unique(subs):
        idx = np.flatnonzero(subs == s)
        seq = preds[idx]
        for j in range(len(seq)):
            win = seq[max(0, j - k + 1) : j + 1]
            vals, cnts = np.unique(win, return_counts=True)
            out[idx[j]] = vals[cnts.argmax()]
    return out


def main():
    zip_path = ROOT / "build/har/BandX-Activity.zip"
    if not zip_path.exists():
        raise FileNotFoundError(f"Missing {zip_path}")
    X, Y, S = load_by_subject(zip_path)
    tr_mask = np.isin(S, TRAIN_IDS)
    te_mask = np.isin(S, TEST_IDS)
    mu = X[tr_mask].mean(0)
    sd = np.maximum(X[tr_mask].std(0), 1e-8)
    x_tr, y_tr = (X[tr_mask] - mu) / sd, Y[tr_mask]
    x_te, y_te, s_te = (X[te_mask] - mu) / sd, Y[te_mask], S[te_mask]

    # 1) Multi-seed stability (seeds 6050, 6051, 6052)
    seeds = [6050, 6051, 6052]
    seed_rows = []
    base_params = None
    base_logits = None
    for seed in seeds:
        p = train_mlp(x_tr, y_tr, seed=seed, qat=False)
        fp_pred = (np.maximum(x_te @ p[0] + p[1], 0) @ p[2] + p[3]).argmax(1)
        m_fp = metrics(y_te, fp_pred)
        m_ptq, logits, cw, cx = eval_ptq(p, x_te, y_te)
        seed_rows.append({"seed": seed, "float": m_fp["accuracy"], "ptq": m_ptq["accuracy"], "ptq_f1": m_ptq["macro_f1"]})
        if seed == 6050:
            base_params, base_logits = p, logits
            base_ptq, clip_w, clip_x = m_ptq, cw, cx
            base_fp = m_fp

    # 2) Quantization ablation (seed 6050)
    per_ch = eval_per_channel_ptq(base_params, x_te, y_te)
    qat_params = train_mlp(x_tr, y_tr, seed=6050, qat=True)
    qat_m, _, _, _ = eval_ptq(qat_params, x_te, y_te)

    # 3) Per-subject accuracy on held-out 27..33 (baseline INT8)
    base_pred = base_logits.argmax(1)
    per_subject = []
    for u in TEST_IDS:
        m = s_te == u
        per_subject.append({
            "subject": int(u),
            "windows": int(m.sum()),
            "correct": int((base_pred[m] == y_te[m]).sum()),
            "accuracy": float((base_pred[m] == y_te[m]).mean()),
        })

    # 4) Logit-margin abstention & 3-window causal majority voting
    sorted_l = np.sort(base_logits, axis=1)
    margins = sorted_l[:, -1] - sorted_l[:, -2]
    abstention = []
    for q in (0, 200, 500, 1000, 2000):
        keep = margins >= q
        abstention.append({
            "margin_min": q,
            "coverage": float(keep.mean()),
            "selective_acc": float((base_pred[keep] == y_te[keep]).mean()) if keep.any() else 0.0,
        })
    vote3_m = metrics(y_te, majority_vote(base_pred, s_te, k=3))

    # 5) 5-fold GroupKFold by subject (all 33 subjects)
    uniq_s = np.unique(S)
    folds = []
    for f in range(5):
        val_s = uniq_s[f::5]
        vm = np.isin(S, val_s)
        tm = ~vm
        f_mu = X[tm].mean(0)
        f_sd = np.maximum(X[tm].std(0), 1e-8)
        fp = train_mlp((X[tm] - f_mu) / f_sd, Y[tm], seed=6050 + f, qat=False)
        fm, _, _, _ = eval_ptq(fp, (X[vm] - f_mu) / f_sd, Y[vm])
        folds.append({
            "fold": f,
            "val_subjects": val_s.tolist(),
            "windows": fm["total"],
            "accuracy": fm["accuracy"],
            "macro_f1": fm["macro_f1"],
        })

    fold_accs = [r["accuracy"] for r in folds]
    fold_f1s = [r["macro_f1"] for r in folds]
    seed_accs = [r["ptq"] for r in seed_rows]
    report = {
        "dataset": "BandX-Activity v1.0",
        "classes": list(LABELS),
        "official_split": {
            "train_subjects": TRAIN_IDS,
            "test_subjects": TEST_IDS,
            "multi_seed": seed_rows,
            "ptq_acc_mean": float(np.mean(seed_accs)),
            "ptq_acc_std": float(np.std(seed_accs)),
            "clip_rate_weights": clip_w,
            "clip_rate_inputs": clip_x,
        },
        "ablation": {
            "float32": {"accuracy": base_fp["accuracy"], "macro_f1": base_fp["macro_f1"]},
            "ptq_global": {"accuracy": base_ptq["accuracy"], "macro_f1": base_ptq["macro_f1"], "confusion": base_ptq["confusion"]},
            "ptq_per_channel": {"accuracy": per_ch["accuracy"], "macro_f1": per_ch["macro_f1"]},
            "qat_ste": {"accuracy": qat_m["accuracy"], "macro_f1": qat_m["macro_f1"]},
            "vote3_causal": {"accuracy": vote3_m["accuracy"], "macro_f1": vote3_m["macro_f1"]},
        },
        "per_subject": per_subject,
        "abstention": abstention,
        "group_kfold_5": {
            "folds": folds,
            "acc_mean": float(np.mean(fold_accs)),
            "acc_std": float(np.std(fold_accs)),
            "f1_mean": float(np.mean(fold_f1s)),
            "f1_std": float(np.std(fold_f1s)),
        },
    }
    out = ROOT / "docs" / "ml-rigor.json"
    out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {out}")
    print(f"Multi-seed PTQ acc: {report['official_split']['ptq_acc_mean']:.4f} +/- {report['official_split']['ptq_acc_std']:.4f}")
    print(f"5-fold GroupKFold acc: {report['group_kfold_5']['acc_mean']:.4f} +/- {report['group_kfold_5']['acc_std']:.4f}, F1: {report['group_kfold_5']['f1_mean']:.4f} +/- {report['group_kfold_5']['f1_std']:.4f}")
    print(f"Ablation: float={base_fp['accuracy']:.4f} ptq={base_ptq['accuracy']:.4f} per_ch={per_ch['accuracy']:.4f} qat={qat_m['accuracy']:.4f} vote3={vote3_m['accuracy']:.4f}")


if __name__ == "__main__":
    main()
