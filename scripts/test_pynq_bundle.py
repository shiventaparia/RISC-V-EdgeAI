"""Exercise the packaging gate with synthetic reports and short test payloads."""
import json
import os
import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
from zipfile import ZipFile

import pynq_bundle as bundle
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


def bitfile(top, payload, timestamp=b"01:02:03"):
    raw = bytes.fromhex("0009 0ff0 0ff0 0ff0 0ff0 00 0001")
    for tag, field in zip(b"abcde", [(top+";\0").encode(), b"7z020clg400\0",
                                     b"2026/01/01\0", timestamp+b"\0", payload]):
        raw += bytes([tag]) + len(field).to_bytes(4 if tag == ord("e") else 2, "big") + field
    return raw


class Preflight(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.build = self.root / "build"
        env = patch.multiple(bundle, ROOT=self.root, BUILD=self.build)
        env.start()
        self.addCleanup(env.stop)
        for item in (*bundle.DOCS, "docs/board-start.txt"):
            path = self.root/item
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_text("test")
        for name, (folder, top, inputs, args) in bundle.IMAGES.items():
            out = self.build/("pynq-"+folder)
            out.mkdir(parents=True)
            if inputs:
                src = self.build/inputs
                src.mkdir(parents=True, exist_ok=True)
                for filename in ("program.hex", "data.hex", "params.hex"):
                    value = inputs if filename == "data.hex" else "same"
                    (out/filename).write_text(value)
                    (src/filename).write_text(value)
            bus = I2C if name in ("live", "stairs", "sensor") else ""
            reports = dict(
                timing=f"| Design : {top}\nAll user specified timing constraints are met.\n"
                       "checking unconstrained_internal_endpoints (0)\n"
                       "  WNS(ns) ... WHS(ns)\n  ----  ----\n  1.111 0 0 3 0.123 0 0 3\n"
                       "Slack (MET) : 1.111ns\nSlack (MET) : 1.200ns\n",
                clocks="raw_clk 10.000 ns\n", pins="| W14 | scl |\n| Y14 | sda |\n| T11 | active |",
                utilization="| Slice LUTs | 4\n| Slice Registers | 3\n| DSPs | 1\n| Block RAM Tile | 0.5",
                route="routable nets...: 9\nfully routed nets...: 9\nnets with routing errors...: 0",
                drc="test", board_io=f"BOARD_IO {args}\n{STARTUP}{bus}PASS\n")
            for key, value in reports.items():
                path = out/(key+".rpt")
                path.write_text(value)
                os.utime(path, (1000000000, 1000000000))
            (out/"har.bit").write_bytes(bitfile(top, name.encode()))
        self.zip = self.build/"PYNQ-Z2-Q48.zip"
        self.ref = self.root/"docs/board-results.json"
        self.ref.write_text(json.dumps({n: bundle.inspect(n, {}) for n in bundle.IMAGES}))
        self.bit = self.build/"pynq-bandx-selftest/har.bit"

    def test_rebuild_and_extraction(self):
        self.bit.write_bytes(bitfile("pynq_z2", b"selftest", b"07:08:09"))
        bundle.package()
        with ZipFile(self.zip) as z:
            z.extractall(self.root/"lab")
        bundle.verify(self.root/"lab")
        actual = json.loads((self.build/"board-results.json").read_bytes())["selftest"]
        self.assertEqual(actual["hold_ns"], 0.123)
        self.assertNotEqual(actual["bitstream_sha256"], json.loads(self.ref.read_bytes())["selftest"]["bitstream_sha256"])
        (self.root/"lab/live/har.bit").write_bytes(b"corrupt")
        with self.assertRaisesRegex(ValueError, "checksum"):
            bundle.verify(self.root/"lab")

    def test_stale_or_interrupted_build_preserves_good_zip(self):
        bundle.package()
        previous = self.zip.read_bytes()
        with patch.object(bundle, "verify", side_effect=ValueError("bad staged ZIP")):
            with self.assertRaisesRegex(ValueError, "staged ZIP"):
                bundle.package()
        self.bit.write_bytes(bitfile("pynq_z2", b"previous firmware monitor"))
        with self.assertRaisesRegex(ValueError, "selftest: configuration"):
            bundle.package()
        bundle.package(candidate=True)
        self.assertTrue((self.build/"board-results.candidate.json").is_file())
        self.assertEqual(self.zip.read_bytes(), previous)
        bundle.verify(self.zip)

    def test_matching_but_unreviewed_roms(self):
        for folder in ("profile/bandx/selftest", "pynq-bandx-selftest"):
            rom = self.build/folder/"data.hex"
            rom.write_bytes(b"changed")
            os.utime(rom, (1000000000, 1000000000))
        with self.assertRaisesRegex(ValueError, "selftest: input_sha256"):
            bundle.package()

    def test_changed_hold_with_unchanged_payload(self):
        report = self.bit.with_name("timing.rpt")
        report.write_text(report.read_text().replace("0.123", "0.124"))
        os.utime(report, (1000000000, 1000000000))
        with self.assertRaisesRegex(ValueError, "selftest: hold_ns"):
            bundle.package()

    def test_extra_archive_member(self):
        bundle.package()
        with ZipFile(self.zip, "a") as z:
            z.writestr("extra/har.bit", b"test")
        with self.assertRaisesRegex(ValueError, "extra ZIP entries"):
            bundle.verify(self.zip)

    def test_consistent_but_wrong_archive(self):
        # The old package can be internally consistent, including every checksum.
        bundle.package()
        with ZipFile(self.zip) as z:
            files = {k: z.read(k) for k in z.namelist()}
        results = json.loads(files["board-results.json"])
        files["live/har.bit"] = files["stairs/har.bit"]
        for key in ("configuration_sha256", "bitstream_sha256"):
            results["live"][key] = results["stairs"][key]
        files["board-results.json"] = json.dumps(results).encode()
        files["SHA256SUMS.txt"] = bundle.checksums(files)
        with ZipFile(self.zip, "w") as z:
            for key, value in files.items():
                z.writestr(key, value)
        with self.assertRaisesRegex(ValueError, "live: configuration"):
            bundle.verify(self.zip)


if __name__ == "__main__":
    unittest.main()
