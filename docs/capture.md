# Capturing motion for a separate validation set

For direct PYNQ-Z2 acquisition, use the [Pmod B sensor guide](live-imu.md). Leave the ESP32 disconnected on that bus. This separate logger uses a different gyroscope range and outputs degrees/s.

The [ESP32 sketch](../sensor/edgeai_imu/edgeai_imu.ino) is a companion tool for collecting recordings. It expects one MPU6050 at address 0x68 on GPIO21 (SDA) and GPIO22 (SCL). It does not modify any existing Arduino project. No captured data or personal media belongs in Git.

## Verify the source

A successful address scan alone cannot confirm identity or that every sample was read. The sketch reads WHO_AM_I, requires the MPU6050 value 0x68, writes and verifies the configuration, and checks the byte count of every 14-byte transaction. A missing byte must never become part of a signed sample. A failed transaction or a frame containing only 0x00 or only 0xff yields a diagnostic and reinitialization. Other IMU variants may require different identification and configuration.

The [MPU6050 register map](https://invensense.tdk.com/wp-content/uploads/2015/02/MPU-6000-Register-Map.pdf) specifies the output registers and sensitivities. This sketch uses ±2 g and ±500 degrees/s. It converts acceleration to m/s² and records angular velocity in degrees/s. [Espressif's Wire API](https://docs.espressif.com/projects/arduino-esp32/en/latest/api/i2c.html) provides transmission status and the number of bytes read.

## Record and inspect

1. Compile for ESP32-WROOM-DA with Arduino ESP32 core 3.3.6. The sketch uses Wire only.
2. Once the correct hardware is available, load the sketch onto the intended ESP32 and identify its actual serial port. Close Serial Monitor before using the live recorder.
3. With the sensor stationary, collect a short diagnostic recording. The host uses Python 3 and pyserial for live input. Substitute your port for the example below.

```sh
arduino-cli compile --fqbn esp32:esp32:esp32da sensor/edgeai_imu
python -m pip install pyserial
python scripts/capture_imu.py --port COM8 --session bench01 --label stationary --seconds 10
```

The mean stationary acceleration magnitude should be near 9.81 m/s². The recorder uses 8.5 to 11.1 m/s² as an initial screening range. Check gyro offsets and inspect the trace before collecting activities. Poor connections, range saturation, incorrect mounting and sensor bias need independent checks.

For an existing text log in the new seven-column format, use `--file path/to/log.txt` instead of `--port COM8`. The first column is the device timestamp in milliseconds. A recording of a serial monitor or six-axis rows without timestamps cannot verify sampling continuity. The host rejects non-finite values, suspect near-zero frames, out-of-range readings, reset markers and sampling intervals outside 35–65 ms. These are conservative collection filters for this 20 Hz logger. They may discard real motion such as free fall.

Use a new pseudonymous session ID for each recording and one known activity per file. The accepted labels are Wa, J, T, Wr, U, D and stationary. Only complete recordings are saved in the ignored `data/raw` folder. Keep stationary checks separate from activity labels. `python scripts/test_capture.py` exercises the parser without a device.

## Before evaluating the classifier

The [BandX model](activity.md) was trained on wrist recordings. Match the placement and orientation, or collect a new training set for the intended position. Confirm the reference dataset's gyro units and axis order before applying its normalization. Keep participants and recording sessions separate across training and evaluation. The capture tool deliberately leaves new recordings out of the published experiment. It does not stream them to the PYNQ-Z2.
