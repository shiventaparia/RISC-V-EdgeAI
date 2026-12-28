"""Verify config/sensor_schema.json stays in sync with RTL, firmware, and Python."""
from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def require(pattern: str, text: str, label: str) -> None:
    if not re.search(pattern, text):
        raise AssertionError(f"Sensor schema drift: missing {label} ({pattern!r})")


def main() -> None:
    schema = json.loads((ROOT / "config/sensor_schema.json").read_text(encoding="utf-8"))
    mpu = (ROOT / "rtl/mpu6050.sv").read_text(encoding="utf-8")
    ino = (ROOT / "sensor/edgeai_imu/edgeai_imu.ino").read_text(encoding="utf-8")
    live = (ROOT / "scripts/live_imu.py").read_text(encoding="utf-8")
    cap = (ROOT / "scripts/capture_imu.py").read_text(encoding="utf-8")
    train = (ROOT / "scripts/train_har.py").read_text(encoding="utf-8")

    # Shared register config checks
    for key, val in schema["registers"].items():
        hex_body = val.lower().removeprefix("0x")
        reg, byte = hex_body[:2], hex_body[2:]
        require(rf"16'h{hex_body}", mpu, f"mpu6050 {key}={val}")
        if key in ("pwr_mgmt_1", "config_dlpf", "accel_config"):
            require(rf"writeChecked\(0x{reg},\s*{int(byte, 16)}\)", ino, f"esp32 {key}={val}")

    # FPGA live range checks
    fpga = schema["fpga_live"]
    require(rf"16'h{fpga['gyro_config_hex'].lower().removeprefix('0x')}", mpu, "mpu6050 gyro_config")
    require(rf"{fpga['accel_lsb_per_g']}", live, "live_imu accel_lsb_per_g")
    require(rf"{fpga['gyro_lsb_per_dps']}", live, "live_imu gyro_lsb_per_dps")
    require(rf"SAMPLES\s*=\s*{schema['window_samples']}", train, "train_har window_samples")

    # ESP32 capture range checks (explicitly documents ±500 dps mismatch!)
    esp = schema["esp32_capture"]
    gyro_byte = int(esp["gyro_config_hex"][-2:], 16)
    require(rf"writeChecked\(0x1b,\s*{gyro_byte}\)", ino, "esp32 gyro_config")
    require(rf"IMU\s*=\s*{schema['i2c_address_hex']}", ino, "esp32 i2c_address")
    require(rf"PERIOD_MS\s*=\s*{schema['poll_period_ms']}", ino, "esp32 poll_period_ms")
    require(rf"sample\s*/\s*{esp['gyro_lsb_per_dps']}", ino, "esp32 gyro_lsb_per_dps")
    require(rf"501", cap, "capture_imu 500 dps bound")

    print("SENSOR SCHEMA PASS: RTL, ESP32 sketch, capture_imu, live_imu, and train_har agree")


if __name__ == "__main__":
    main()
