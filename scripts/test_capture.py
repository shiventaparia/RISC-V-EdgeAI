"""Offline serial parser tests. No physical sensor is exercised."""
from capture_imu import HEADER, collect
import unittest


class CaptureTests(unittest.TestCase):
    def setUp(self):
        self.rows = [f"{1000+50*i},0.0,0.0,9.807,0.125,0.0,-0.01" for i in range(40)]

    def test_clean(self):
        session = collect(["ESP32 boot", HEADER, *self.rows], 40)
        self.assertEqual(len(session), 40)
        self.assertEqual(session[-1][0], 2950)

    def test_rejected(self):
        for row in ["1100,-0.001,-0.001,-0.001,-0.000,-0.000,-0.000",
                    "1100,0,0,9.8,nan,0,0", "1100,0,0,9.8,0,0,700",
                    "1150,0,0,9.8,0,0,0", "1050,0,0,9.8,0,0,0",
                    "0,0,9.8,0,0,0", "# read failed", HEADER]:
            with self.subTest(row=row), self.assertRaises(ValueError):
                collect(self.rows[:2] + [row] + self.rows[3:], 40)
        with self.assertRaises(ValueError):
            collect(self.rows[:39], 40)


if __name__ == "__main__":
    unittest.main()
