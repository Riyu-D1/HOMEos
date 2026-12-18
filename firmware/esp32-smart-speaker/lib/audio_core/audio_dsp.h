#pragma once

#include <stddef.h>
#include <stdint.h>

// Portable PCM helpers. These run on the host tests and on the ESP32.
// Sample-rate and slot geometry are fixed for this milestone so the I2S
// clocks stay inside both parts' supported ranges.

static constexpr uint32_t kPcmRateHz = 16000;
static constexpr uint32_t kMicSlotBits = 32;
static constexpr uint32_t kMicFrameChannels = 2;
static constexpr uint32_t kSpeakerSlotBits = 16;
static constexpr uint32_t kSpeakerFrameChannels = 2;

// INMP441 requires 64 SCK cycles per stereo frame.
static constexpr uint32_t kMicBclkHz = kPcmRateHz * kMicSlotBits * kMicFrameChannels;
// MAX98357A accepts a BCLK that is 32x, 48x, or 64x LRCLK. 16-bit stereo is 32x.
// 512 kHz is intentionally not the 256 kHz clock that has extra startup rules.
static constexpr uint32_t kSpeakerBclkHz =
    kPcmRateHz * kSpeakerSlotBits * kSpeakerFrameChannels;

static_assert(kMicBclkHz == 1024000u, "microphone bit clock");
static_assert(kMicBclkHz == 64u * kPcmRateHz, "INMP441 64x frame");
static_assert(kSpeakerBclkHz == 512000u, "speaker bit clock");
static_assert(kSpeakerBclkHz / kPcmRateHz == 32u, "MAX98357A 32x frame");
static_assert(kSpeakerBclkHz != 256000u, "avoid the 256 kHz startup case");
static_assert(kSpeakerBclkHz > 243200u, "MAX98357A minimum BCLK");

struct Level {
  int16_t peak;
  int32_t rms;
  int32_t dc;
  uint32_t clips;
  uint32_t samples;
};

struct Meter {
  int64_t sum;
  int64_t sumSquares;
  int16_t peak;
  uint32_t clips;
  uint32_t samples;

  void reset();
  void add(int16_t sample);
  Level finish() const;
};

int16_t saturate16(int32_t value);
int16_t pcm16FromI2sSlot(int32_t raw, uint8_t shift);
int16_t applyVolume(int16_t sample, uint8_t percent);
void applyVolumeInPlace(int16_t* samples, size_t count, uint8_t percent);
size_t interleaveStereo(const int16_t* mono, size_t count, int16_t* stereoOut);
int16_t sineSample(uint16_t phase);
uint16_t tonePhaseStep(uint32_t frequencyHz, uint32_t sampleRateHz);
void renderTone(int16_t* destination, size_t count, uint16_t* phase, uint16_t step);
double dbfsFromRms(int32_t rms);
