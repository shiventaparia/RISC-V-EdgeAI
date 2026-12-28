// Single MPU6050 on an ESP32-WROOM-DA. No external IMU library required.
// Records raw motion in SI acceleration and degrees/s. Diagnostics start with #.
#include <Wire.h>

constexpr uint8_t IMU = 0x68;
constexpr uint32_t PERIOD_MS = 50;
uint32_t next_sample;
bool configured = false;

bool readRegisters(uint8_t reg, uint8_t *dst, size_t count) {
  Wire.beginTransmission(IMU);
  Wire.write(reg);
  if (Wire.endTransmission(false) != 0) return false;
  if (Wire.requestFrom(IMU, count, true) != count) return false;
  for (size_t i = 0; i < count; ++i) {
    int c = Wire.read();
    if (c < 0) return false;
    dst[i] = uint8_t(c);
  }
  return true;
}

bool writeChecked(uint8_t reg, uint8_t value) {
  Wire.beginTransmission(IMU);
  Wire.write(reg);
  Wire.write(value);
  if (Wire.endTransmission() != 0) return false;
  delay(10);
  uint8_t actual;
  return readRegisters(reg, &actual, 1) && actual == value;
}

bool configureImu() {
  uint8_t who;
  if (!readRegisters(0x75, &who, 1)) {
    Serial.println("# no response");
    return false;
  }
  if (who != 0x68) {
    Serial.printf("# unsupported WHO_AM_I=0x%02x\n", who);
    return false;
  }
  // Wake, low-pass filter, +/- 500 deg/s and +/- 2 g.
  if (!writeChecked(0x6b, 1) || !writeChecked(0x1a, 5) ||
      !writeChecked(0x1b, 8) || !writeChecked(0x1c, 0)) {
    Serial.println("# configuration failed");
    return false;
  }
  delay(100);
  return true;
}

void setup() {
  Serial.begin(115200);
  Wire.begin(21, 22, 100000);
  Wire.setTimeOut(20);
}

void loop() {
  if (!configured) {
    if (!configureImu()) {
      delay(1000);
      return;
    }
    configured = true;
    Serial.println("time_ms,ax_ms2,ay_ms2,az_ms2,gx_dps,gy_dps,gz_dps");
    next_sample = millis();
  }
  uint32_t now = millis();
  if (int32_t(now - next_sample) < 0) {
    delay(1);
    return;
  }
  next_sample += PERIOD_MS;
  if (int32_t(now - next_sample) >= 0) next_sample = now + PERIOD_MS;

  uint8_t raw[14];
  if (!readRegisters(0x3b, raw, sizeof(raw))) {
    Serial.printf("# read failed at %lu\n", (unsigned long)now);
    configured = false;
    return;
  }
  bool allZero = true, allOnes = true;
  for (uint8_t byteValue : raw) {
    allZero &= byteValue == 0;
    allOnes &= byteValue == 0xff;
  }
  if (allZero || allOnes) {
    Serial.printf("# invalid frame at %lu\n", (unsigned long)now);
    configured = false;
    return;
  }
  Serial.print(now);
  for (int axis = 0; axis < 6; ++axis) {
    int i = axis < 3 ? 2*axis : 2*axis + 2; // skip temperature
    int16_t sample = int16_t((uint16_t(raw[i]) << 8) | raw[i+1]);
    Serial.print(',');
    Serial.print(axis < 3 ? sample * (9.80665 / 16384.0) : sample / 65.5, 5);
  }
  Serial.println();
}
