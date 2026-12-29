"""Small deterministic checks. No participant recordings are needed."""
import unittest

from stair_features import FOLDS, LAGS, SEEDS, representations
from train_har import TRAIN, TEST, features, np, train


class FeatureTests(unittest.TestCase):
    def test_analytic_ramp_and_constant(self):
        samples = np.zeros((2, 40, 6))
        ramp = np.arange(40, dtype=float)
        samples[0, :, 2] = ramp
        views = dict(representations(samples))
        np.testing.assert_array_equal(views["range"], features(samples))
        for candidate in views.values():
            self.assertEqual(candidate.shape, (2, 24))
            np.testing.assert_array_equal(candidate[:, :12], views["range"][:, :12])
            np.testing.assert_array_equal(candidate[:, 18:], views["range"][:, 18:])
            np.testing.assert_array_equal(candidate[1], np.zeros(24))
        for lag in LAGS:
            np.testing.assert_allclose(views[f"lag{lag}"][0, 12:18], [0, 0, lag, 0, 0, 0])
        for name in ("vertical", "magnitude"):
            np.testing.assert_allclose(views[name][0, 12:18], [ramp.std(), 39, 1, 5, 10, 20])

    def test_orientation_and_gyroscope_independence(self):
        samples = np.random.default_rng(321).normal(size=(5, 40, 6))
        original = dict(representations(samples))
        # Rotate 90 degrees about z and replace the gyroscope readings.
        changed = samples[:, :, [1, 0, 2, 3, 4, 5]].copy()
        changed[:, :, 0] *= -1
        changed[:, :, 3:] = 0
        rotated = dict(representations(changed))
        for name in ("vertical", "magnitude"):
            np.testing.assert_allclose(rotated[name][:, 12:18], original[name][:, 12:18])
        with self.assertRaises(ValueError):
            list(representations(samples[:, :-1]))

    def test_train_only_and_default_seed(self):
        people = [p for group in FOLDS for p in group]
        self.assertEqual(sorted(people), list(TRAIN))
        self.assertTrue(set(people).isdisjoint(TEST))
        x = np.arange(144, dtype=float).reshape(6, 24)/144
        y = np.arange(6)
        default = train(x, y)
        for p, q in zip(default, train(x, y, seed=6050)):
            np.testing.assert_array_equal(p, q)
        self.assertFalse(np.array_equal(default[0], train(x, y, seed=SEEDS[1])[0]))


if __name__ == "__main__":
    unittest.main()
