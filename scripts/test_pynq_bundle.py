"""Exercise the packaging gate without Vivado, ROMs or bitstreams."""
import unittest

from pynq_bundle import bundle_links, check_board_io, configuration


# Synthetic records, not measurements.
STARTUP = """LINK startup 1 1.000 0.000
LINK startup 2 1.000 0.100
LINK startup 3 1.000 0.200
"""
I2C = """LINK scl 1 1.000 0.001
LINK sda 1 1.000 0.002
"""
LIVE = "BOARD_IO bandx live\n" + STARTUP + I2C + "PASS\n"


class BoardIO(unittest.TestCase):
    def test_extracted_guide_links(self):
        files = {"START-HERE.txt", "board-results.json", "docs/live-imu.md", "docs/images/a.svg"}
        links = ("[guide](board-start.txt) [hash](board-results.json) [pins](live-imu.md#wiring) "
                 "![plot](images/a.svg) [RTL](../rtl/imu_i2c.sv) [web](https://example.org)")
        expected = ("[guide](../START-HERE.txt) [hash](../board-results.json) "
                    "[pins](live-imu.md#wiring) ![plot](images/a.svg) "
                    "[RTL](https://github.com/shiventaparia/RISC-V-EdgeAI/blob/abc/rtl/imu_i2c.sv) "
                    "[web](https://example.org)")
        self.assertEqual(bundle_links(links, files, "abc"), expected)

    def test_bitstream_boundaries(self):
        raw = (bytes.fromhex("0009 0ff0 0ff0 0ff0 0ff0 00 0001") +
               b"a\x00\x06demo;\x00b\x00\x0c7z020clg400\x00" +
               b"c\x00\x0b2026/01/01\x00d\x00\x0901:02:03\x00e\x00\x00\x00\x04data")
        for image in (raw, raw.replace(b"01:02", b"04:05")):
            self.assertEqual(configuration(image, "demo"), b"data")
        for image in (raw[:-1], raw + b"extra", raw.replace(b"7z020", b"7z010"),
                      raw.replace(b"demo", b"test"), raw[:12], raw[1:]):
            with self.subTest(image=image), self.assertRaises(ValueError):
                configuration(image, "demo")

    def test_all_images(self):
        for name, args in [("fast", "bandx fast"), ("selftest", "bandx selftest"),
                           ("energy", "bandx energy"), ("live", "bandx live"),
                           ("stairs", "stairs live"), ("sensor", "bandx imu")]:
            with self.subTest(name=name):
                bus = name in ("sensor", "live", "stairs")
                rows = STARTUP + (I2C if bus else "")
                links = check_board_io(name, f"BOARD_IO {args}\n{rows}PASS\n")
                self.assertEqual(len(links), 5 if bus else 3)
                self.assertEqual(links["startup 1"]["hold_ns"], 0)
                if bus:
                    self.assertEqual(links["sda 1"]["hold_ns"], 0.002)

    def test_reject_incomplete_or_inconsistent_proof(self):
        for faulty in ["", LIVE.replace("PASS", "FAIL"), LIVE.replace("bandx", "stairs"),
                       LIVE.replace(I2C, ""), LIVE.replace("sda", "scl"), LIVE + "PASS\n",
                       LIVE.replace("startup 2", "startup 4"), LIVE.replace("0.001", "-0.001"),
                       LIVE.replace("1.000", "-1.000"), LIVE.replace("0.002", "NaN"),
                       LIVE.replace("0.002", "")]:
            with self.subTest(faulty=faulty), self.assertRaises(ValueError):
                check_board_io("live", faulty)


if __name__ == "__main__":
    unittest.main()
