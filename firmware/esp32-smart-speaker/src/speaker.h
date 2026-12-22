#pragma once

#include <stddef.h>
#include <stdint.h>

struct SpeakerWrite {
  bool ok;
  size_t samples;
  uint32_t clips;
};

class Speaker {
 public:
  bool install();
  void uninstall();
  void holdLinesLow();
  bool installed() const { return installed_; }
  const char* lastError() const { return error_; }
  uint32_t driverRateHz() const { return driverRateHz_; }

  // Applies software volume, duplicates the mono sample onto both I2S slots,
  // and writes a 16-bit stereo frame. Both slots carry the same audio so the
  // amplifier's left/right/mix SD_MODE setting still produces sound.
  SpeakerWrite writeMono(const int16_t* samples, size_t count, uint8_t volumePercent);
  bool writeSilence(size_t sampleCount);

 private:
  void setError(const char* message);
  bool installed_ = false;
  uint32_t driverRateHz_ = 0;
  char error_[96] = {};
};
