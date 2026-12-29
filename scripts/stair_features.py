"""Compare candidate input representations on training participants only."""
import csv
import hashlib
from zipfile import ZipFile

from stairs import ARCHIVE, FOLDS, OUT, evaluate, fit
from train_har import SAMPLES, TEST, TRAIN, features, np, raw_windows

LAGS = (5, 10, 15, 20, 25)
SEEDS = (6050, 6051, 6052)
WEIGHTS = (1, 2.5, 4)
METRICS = ("accuracy", "macro_f1", "up_recall", "down_recall", "stair_f1", "score")


def change(x, lag):
    """Mean absolute change over a sample lag, without wraparound."""
    return np.abs(x[:, lag:] - x[:, :-lag]).mean(axis=1)


def representations(windows):
    """Replace just the six ranges. Leave the original 24-byte format intact."""
    if windows.ndim != 3 or windows.shape[1:] != (SAMPLES, 6):
        raise ValueError("Expected complete 40-sample windows on six axes")
    base = features(windows)
    yield "range", base
    for lag in LAGS:
        alt = base.copy()
        alt[:, 12:18] = change(windows, lag)
        yield f"lag{lag}", alt

    accel = windows[:, :, :3]
    gravity = accel.mean(axis=1)
    unit = gravity / np.maximum(np.linalg.norm(gravity, axis=1, keepdims=True), 1e-8)
    vertical = np.einsum("nic,nc->ni", accel, unit)
    magnitude = np.linalg.norm(accel, axis=2)
    for name, signal in (("vertical", vertical), ("magnitude", magnitude)):
        alt = base.copy()
        alt[:, 12:18] = np.column_stack([
            signal.std(axis=1), np.ptp(signal, axis=1),
            *(change(signal, lag) for lag in (1, 5, 10, 20)),
        ])
        yield name, alt


def partitions():
    subjects = [p for fold in FOLDS for p in fold]
    if sorted(subjects) != list(TRAIN) or set(subjects).intersection(TEST):
        raise ValueError("Each training subject must occur in exactly one fold")
    if hashlib.md5(ARCHIVE.read_bytes()).hexdigest() != "8018566898d8a1b4c00fd7ca781df898":
        raise ValueError("BandX v1.0 archive required")
    with ZipFile(ARCHIVE) as archive:
        for people in FOLDS:
            windows, labels = raw_windows(archive, people)
            yield dict(representations(windows)), labels


def cross_validate(parts, weight, seed):
    for i, valid in enumerate(parts):
        others = parts[:i] + parts[i+1:]
        train = tuple(np.concatenate(col) for col in zip(*others))
        result, _ = evaluate(fit(train, weight, seed=seed), valid)
        stairs = np.mean(result["f1"][4:])
        yield (result["accuracy"], result["macro"], *result["recall"][4:],
               stairs, (result["macro"] + stairs) / 2)


def main():
    folds = list(partitions())
    OUT.mkdir(exist_ok=True, parents=True)
    # Keep the per-fit record separate from the released validation and test files.
    with (OUT / "feature_folds.csv").open("w", newline="") as detail, (
        OUT / "feature_summary.csv"
    ).open("w", newline="") as summary:
        rows = csv.writer(detail, lineterminator="\n")
        table = csv.writer(summary, lineterminator="\n")
        rows.writerow(("features", "weight", "seed", "fold", *METRICS))
        table.writerow(("features", "weight", *METRICS,
                        *(f"fold{i+1}_score" for i in range(len(folds)))))
        for name in folds[0][0]:
            parts = [(views[name], labels) for views, labels in folds]
            for weight in WEIGHTS:
                scores = []
                for seed in SEEDS:
                    results = list(cross_validate(parts, weight, seed))
                    scores.append(results)
                    for i, result in enumerate(results, 1):
                        rows.writerow((name, weight, seed, i, *result))
                by_fold = np.mean(scores, axis=0)
                values = [*by_fold.mean(axis=0), *by_fold[:, -1]]
                table.writerow((name, weight, *(f"{v:.6f}" for v in values)))
                print(name, weight, f"score {values[5]:.5f}", flush=True)


if __name__ == "__main__":
    main()
