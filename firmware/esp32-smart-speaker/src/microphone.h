#pragma once

#include <stddef.h>
#include <stdint.h>

#include "audio_dsp.h"

class Microphone {
 public:
  bool install();
  void uninstall();
  bool installed() const { return installed_; }
  const char* lastError() const { return error_; }
  uint32_t driverRateHz() const { return driverRateHz_; }

  uint8_t shift() const { return shift_; }
  void setShift(uint8_t shift) { shift_ = shift > 31 ? 31 : shift; }
  int slot() const { return slot_; }
  void setSlot(int slot) { slot_ = slot == 1 ? 1 : 0; }

  // Reads stereo 32-bit slots and converts the selected slot to PCM16.
  void idleClocks();
  size_t readPcm(int16_t* destination, size_t sampleCount, uint32_t timeoutMs);
  size_t readRawFrames(int32_t* slot0, int32_t* slot1, size_t frames, uint32_t timeoutMs);

 private:
  void setError(const char* message);
  void pendingClear();
  bool installed_ = false;
  uint8_t shift_ = 16;
  int slot_ = 0;
  uint32_t driverRateHz_ = 0;
  uint8_t pending_[8] = {};
  size_t pendingLen_ = 0;
  char error_[96] = {};
};
