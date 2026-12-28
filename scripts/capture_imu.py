"""Save one labeled, uninterrupted 20 Hz ESP32 recording outside version control."""
import argparse
import csv
import math
from pathlib import Path
import re
import time

RAW = Path(__file__).resolve().parents[1] / "data/raw"
HEADER = "time_ms,ax_ms2,ay_ms2,az_ms2,gx_dps,gy_dps,gz_dps"
LABELS = ("Wa", "J", "T", "Wr", "U", "D", "stationary")


def collect(lines, samples):
    rows = []
    for line in lines:
        line = line.strip()
        if not line:
            continue
        if line.startswith("#") or line == HEADER:
            if rows:
                raise ValueError(f"Interrupted recording after {len(rows)} samples: {line}")
            if line.startswith("#"):
                print(line)
            continue
        fields = line.split(",")
        if len(fields) != 7:
            if not rows and not line[0].isdigit():
                continue  # boot banner
            raise ValueError("Expected timestamp and six axes from edgeai_imu")
        timestamp = int(fields[0])
        values = tuple(map(float, fields[1:]))
        if timestamp < 0 or not all(map(math.isfinite, values)):
            raise ValueError("Invalid time or non-finite sensor value")
        if rows and not 35 <= timestamp - rows[-1][0] <= 65:
            raise ValueError(f"Unexpected interval at {timestamp} ms, restart the recording")
        if max(map(abs, values[:3])) < 0.002 and max(map(abs, values[3:])) < 0.002:
            raise ValueError(f"Suspect near-zero frame at {timestamp} ms")
        if max(map(abs, values[:3])) > 19.62 or max(map(abs, values[3:])) > 501:
            raise ValueError("Out of range for the configured accelerometer or gyro")
        rows.append((timestamp, *values))
        if len(rows) == samples:
            return rows
    raise ValueError(f"Incomplete recording, got {len(rows)} of {samples} frames")


def serial_lines(port, seconds):
    import serial  # optional dependency for live capture only

    with serial.Serial(port, 115200, timeout=1) as device:
        deadline = time.monotonic() + seconds + 15
        while time.monotonic() < deadline:
            line = device.readline()
            if line:
                yield line.decode("ascii", errors="replace")


def main():
    parser = argparse.ArgumentParser()
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--port")
    source.add_argument("--file", type=Path, help="Saved edgeai_imu serial log")
    parser.add_argument("--session", required=True, help="Pseudonymous session ID")
    parser.add_argument("--label", choices=LABELS, required=True)
    parser.add_argument("--seconds", type=int, default=60)
    args = parser.parse_args()
    if not re.fullmatch(r"[a-zA-Z0-9_-]{1,60}", args.session) or not 2 <= args.seconds <= 3600:
        parser.error("Use a short alphanumeric session ID and 2 to 3600 seconds")
    path = RAW / f"{args.session}-{args.label}.csv"
    if path.exists():
        parser.error("Recording already exists, use a new session ID")
    count = args.seconds * 20
    if args.port:
        lines = serial_lines(args.port, args.seconds)
        try:
            rows = collect(lines, count)
        finally:
            lines.close()
    else:
        with args.file.open(encoding="utf-8-sig") as lines:
            rows = collect(lines, count)
    if args.label == "stationary":
        gravity = sum(math.hypot(*row[1:4]) for row in rows) / len(rows)
        print(f"Mean acceleration norm {gravity:.3f} m/s^2")
        if not 8.5 <= gravity <= 11.1:
            raise ValueError("Stationary acceleration check failed")
    RAW.mkdir(parents=True, exist_ok=True)
    with path.open("x", encoding="ascii", newline="") as output:
        writer = csv.writer(output)
        writer.writerow(["session", "label", *HEADER.split(",")])
        writer.writerows((args.session, args.label, *row) for row in rows)
    print(f"Saved {len(rows)} samples to {path}")


if __name__ == "__main__":
    main()
