#include "audio_dsp.h"

#include <cmath>

int16_t saturate16(int32_t value) {
  if (value > 32767) {
    return 32767;
  }
  if (value < -32768) {
    return -32768;
  }
  return static_cast<int16_t>(value);
}

int16_t pcm16FromI2sSlot(int32_t raw, uint8_t shift) {
  if (shift > 31) {
    shift = 31;
  }
  return saturate16(raw >> shift);
}

int16_t applyVolume(int16_t sample, uint8_t percent) {
  if (percent > 100) {
    percent = 100;
  }
  return saturate16(static_cast<int32_t>(sample) * static_cast<int32_t>(percent) / 100);
}

void applyVolumeInPlace(int16_t* samples, size_t count, uint8_t percent) {
  for (size_t i = 0; i < count; ++i) {
    samples[i] = applyVolume(samples[i], percent);
  }
}

size_t interleaveStereo(const int16_t* mono, size_t count, int16_t* stereoOut) {
  for (size_t i = 0; i < count; ++i) {
    stereoOut[2 * i] = mono[i];
    stereoOut[2 * i + 1] = mono[i];
  }
  return count * 2;
}

void Meter::reset() {
  sum = 0;
  sumSquares = 0;
  peak = 0;
  clips = 0;
  samples = 0;
}

void Meter::add(int16_t sample) {
  const int32_t value = sample;
  sum += value;
  sumSquares += static_cast<int64_t>(value) * value;
  if (sample == static_cast<int16_t>(-32768)) {
    peak = 32767;
    ++clips;
  } else {
    const int16_t magnitude = sample >= 0 ? sample : static_cast<int16_t>(-sample);
    if (magnitude > peak) {
      peak = magnitude;
    }
    if (sample == 32767) {
      ++clips;
    }
  }
  ++samples;
}

Level Meter::finish() const {
  Level level{};
  level.peak = peak;
  level.clips = clips;
  level.samples = samples;
  if (samples == 0) {
    return level;
  }
  level.dc = static_cast<int32_t>(sum / static_cast<int64_t>(samples));
  const double meanSquare = static_cast<double>(sumSquares) / static_cast<double>(samples);
  level.rms = static_cast<int32_t>(sqrt(meanSquare));
  return level;
}

int16_t sineSample(uint16_t phase) {
  // 256-step table built on first use. A test tone does not need a libm call per sample.
  static int16_t table[256];
  static bool ready = false;
  if (!ready) {
    for (int i = 0; i < 256; ++i) {
      const double angle = (2.0 * 3.141592653589793 * i) / 256.0;
      table[i] = static_cast<int16_t>(sin(angle) * 32767.0);
    }
    ready = true;
  }
  return table[phase >> 8];
}

uint16_t tonePhaseStep(uint32_t frequencyHz, uint32_t sampleRateHz) {
  if (sampleRateHz == 0) {
    return 0;
  }
  return static_cast<uint16_t>((static_cast<uint64_t>(frequencyHz) * 65536ull) / sampleRateHz);
}

void renderTone(int16_t* destination, size_t count, uint16_t* phase, uint16_t step) {
  uint16_t cursor = *phase;
  for (size_t i = 0; i < count; ++i) {
    destination[i] = sineSample(cursor);
    cursor = static_cast<uint16_t>(cursor + step);
  }
  *phase = cursor;
}

double dbfsFromRms(int32_t rms) {
  if (rms <= 0) {
    return -120.0;
  }
  return 20.0 * log10(static_cast<double>(rms) / 32768.0);
}
