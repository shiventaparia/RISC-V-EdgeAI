"""Subject-held-out selection of a hardware-compatible stair model."""
import argparse
import hashlib
import json
from zipfile import ZipFile
from train_har import LABELS, ROOT, TEST, TRAIN, dataset, np, quant, train, write_image
from har_image import SHIFT

OUT = ROOT / "build/stairs"
ARCHIVE = ROOT / "build/har/BandX-Activity.zip"
FOLDS = [list(TRAIN)[i::4] for i in range(4)]
GRID = (1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10, 12)


def fit(data, weight, *, seed=6050):
    x, y = data
    mu, sd = x.mean(0), np.maximum(x.std(0), 1e-8)
    w1, b1, w2, b2 = train((x-mu)/sd, y, weight, seed=seed)
    return dict(mean=mu, std=sd, w1=quant(w1, 64), w2=quant(w2, 64),
                b1=np.rint(b1*2048).astype(np.int32), b2=np.rint(b2*1024).astype(np.int32))


def evaluate(model, data):
    x, truth = data
    q = quant((x-model["mean"])/model["std"], 32)
    h = np.clip((q @ model["w1"] + model["b1"]) >> SHIFT, 0, 127)
    pred = (h @ model["w2"] + model["b2"]).argmax(1)
    cm = np.zeros((6, 6), dtype=int)
    np.add.at(cm, (truth,pred), 1)
    if not (cm.sum(1)>0).all():
        raise ValueError("Validation must include every class")
    recall = np.diag(cm)/cm.sum(1)
    f1 = 2*np.diag(cm)/(cm.sum(0)+cm.sum(1))
    stats = dict(accuracy=float(np.trace(cm)/cm.sum()), macro=float(f1.mean()),
                 recall=recall.tolist(), f1=f1.tolist(), confusion=cm.tolist())
    return stats, q


def select(z):
    partitions = [dataset(z, fold) for fold in FOLDS]
    candidates = []
    for weight in GRID:
        rows = []
        for i, valid in enumerate(partitions):
            others = partitions[:i] + partitions[i+1:]
            fitting = tuple(np.concatenate(v) for v in zip(*others))
            rows.append(evaluate(fit(fitting, weight), valid)[0])
        scores = {k: np.mean([r[k] for r in rows],axis=0).tolist()
                  for k in ("accuracy","macro","recall","f1")}
        print(weight, *(round(v,4) for v in (scores["accuracy"], scores["macro"],
                                             *scores["recall"])), flush=True)
        candidates.append(dict(weight=weight, folds=rows, **scores))
    # Emphasize stair F1 (precision AND recall) alongside all six classes.
    best = max(candidates, key=lambda s: (s["macro"] + np.mean(s["f1"][4:]))/2)
    result = dict(validation=FOLDS, candidates=candidates,
                  selected=best["weight"])
    print("Validation selection", best["weight"])
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--test", action="store_true", help="Refit and evaluate a frozen choice")
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    if hashlib.md5(ARCHIVE.read_bytes()).hexdigest() != "8018566898d8a1b4c00fd7ca781df898":
        raise ValueError("BandX v1.0 archive required")
    with ZipFile(ARCHIVE) as z:
        path = OUT / "validation.json"
        if not args.test:
            path.write_text(json.dumps(select(z), indent=2)+"\n")
            return
        validation = json.loads(path.read_text())
        if validation["validation"] != FOLDS:
            raise ValueError("Unexpected subject split")
        model = fit(dataset(z, TRAIN), validation["selected"])
        scores, q = evaluate(model, dataset(z, TEST))
        print(json.dumps(scores))
        layers = [list(zip(model["b"+i].tolist(),model["w"+i].T.tolist())) for i in ("1","2")]
        write_image(OUT / "full", layers, q.tolist())
        np.savez(OUT / "model.npz", **model, labels=LABELS)
        (OUT / "test.json").write_text(json.dumps(scores, indent=2)+"\n")


if __name__ == "__main__":
    main()
