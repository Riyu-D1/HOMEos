#pragma once

#include <stdint.h>

// Bring-up firmware for a classic ESP32, a MAX98357A, and an INMP441-style
// I2S microphone feeding the Google Home Mini driver. The GPIO numbers match
// the soldered wiring and are not runtime-configurable.

static constexpr char kFirmwareVersion[] = "0.1.0";

static constexpr int kAmpBclkPin = 26;
static constexpr int kAmpLrclkPin = 25;
static constexpr int kAmpDinPin = 22;

static constexpr int kMicSckPin = 14;
static constexpr int kMicWsPin = 13;
static constexpr int kMicSdPin = 34;

// Independent controllers. A single I2S port shares BCLK/WS between RX and TX,
// which this wiring does not do. The original ESP32 has one APLL, so neither
// port is configured to take it.
static constexpr int kSpeakerI2sPort = 0;
static constexpr int kMicI2sPort = 1;

static constexpr uint32_t kSampleRateHz = 16000;

// 8% is about -22 dB below full scale. The amplifier gain pin is a hardware
// setting (9 dB with GAIN left open, per the MAX98357A datasheet) and can be
// higher on a breakout, so software volume starts low on purpose.
static constexpr uint8_t kDefaultVolumePercent = 8;
static constexpr uint8_t kVolumeConfirmAbove = 25;

// INMP441 is 24-bit left-justified inside a 32-bit I2S slot. Keeping the top
// 16 bits is the matching PCM16 conversion. MIC_SHIFT can move this if a
// raw dump shows a different alignment.
static constexpr uint8_t kDefaultMicShift = 16;
static constexpr int kDefaultMicSlot = 0;

static constexpr uint32_t kDefaultCaptureMs = 2000;
static constexpr uint32_t kMinCaptureMs = 100;
static constexpr uint32_t kMaxCaptureMs = 5000;
static constexpr uint32_t kDefaultToneHz = 440;
static constexpr uint32_t kDefaultToneMs = 1000;
static constexpr uint32_t kToneFadeMs = 10;

static constexpr int kDmaBufCount = 6;
static constexpr int kDmaBufLen = 128;

static constexpr size_t kPlaybackRingSamples = 8192;
