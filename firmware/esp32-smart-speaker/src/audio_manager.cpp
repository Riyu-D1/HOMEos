#include "audio_manager.h"

#include <Arduino.h>
#include <cstdio>
#include <cstring>

#include "esp_heap_caps.h"

#include "audio_dsp.h"
#include "config.h"

static_assert(kSampleRateHz == kPcmRateHz, "sample rate mismatch");

void AudioManager::begin(uint8_t volumePercent) {
  volume_ = volumePercent > 100 ? kDefaultVolumePercent : volumePercent;
  ampAcknowledged_ = false;
  speaker_.holdLinesLow();
  microphone_.setShift(kDefaultMicShift);
  microphone_.setSlot(kDefaultMicSlot);
  microphone_.idleClocks();
}

void AudioManager::setPoll(PollFn poll, void* context) {
  poll_ = poll;
  pollContext_ = context;
}

void AudioManager::setUplink(UplinkFn uplink, void* context) {
  uplink_ = uplink;
  uplinkContext_ = context;
}

void AudioManager::poll() {
  if (poll_ != nullptr) {
    poll_(pollContext_);
  }
}

void AudioManager::requestStop() {
  stopRequested_ = true;
}

bool AudioManager::consumeStop() {
  poll();
  if (!stopRequested_) {
    return false;
  }
  stopRequested_ = false;
  return true;
}

void AudioManager::acknowledgeAmplifier() {
  ampAcknowledged_ = true;
}

bool AudioManager::setVolume(uint8_t percent, bool confirm, const char** reason) {
  if (percent > 100) {
    if (reason != nullptr) {
      *reason = "volume must be 0 to 100";
    }
    return false;
  }
  if (percent > kVolumeConfirmAbove && !confirm) {
    if (reason != nullptr) {
      *reason = "above 25 percent requires CONFIRM";
    }
    return false;
  }
  volume_ = percent;
  return true;
}

bool AudioManager::prepareMicrophone(Print& out) {
  if (speaker_.installed()) {
    speaker_.uninstall();
  }
  if (microphone_.installed()) {
    return true;
  }
  if (!microphone_.install()) {
    out.printf("Microphone init failed: %s\n", microphone_.lastError());
    microphone_.idleClocks();
    return false;
  }
  out.printf("Microphone I2S%d up. BCLK target %u Hz, driver rate %u Hz, slot %d, shift %u.\n",
             kMicI2sPort, static_cast<unsigned>(kMicBclkHz),
             static_cast<unsigned>(microphone_.driverRateHz()), microphone_.slot(),
             static_cast<unsigned>(microphone_.shift()));
  return true;
}

bool AudioManager::prepareSpeaker(Print& out) {
  if (!ampAcknowledged_) {
    out.println("Speaker is locked. Complete the power checklist, then send AMP_ACK.");
    return false;
  }
  if (microphone_.installed()) {
    microphone_.uninstall();
  }
  if (speaker_.installed()) {
    return true;
  }
  if (!speaker_.install()) {
    out.printf("Speaker init failed: %s\n", speaker_.lastError());
    speaker_.holdLinesLow();
    return false;
  }
  out.printf("Speaker I2S%d up. BCLK target %u Hz (32 x 16 kHz), driver rate %u Hz, volume %u%%.\n",
             kSpeakerI2sPort, static_cast<unsigned>(kSpeakerBclkHz),
             static_cast<unsigned>(speaker_.driverRateHz()), static_cast<unsigned>(volume_));
  return true;
}

void AudioManager::releaseRecording() {
  if (recording_ != nullptr) {
    heap_caps_free(recording_);
    recording_ = nullptr;
  }
  recordingSamples_ = 0;
  recordingCapacity_ = 0;
}

bool AudioManager::micTest(uint32_t durationMs, Print& out) {
  if (busy_) {
    out.println("Audio is busy.");
    return false;
  }
  if (durationMs < kMinCaptureMs) {
    durationMs = kMinCaptureMs;
  }
  if (durationMs > 10000) {
    durationMs = 10000;
  }
  busy_ = true;
  stopRequested_ = false;
  if (!prepareMicrophone(out)) {
    busy_ = false;
    return false;
  }

  int32_t slot0[8] = {};
  int32_t slot1[8] = {};
  const size_t preview = microphone_.readRawFrames(slot0, slot1, 8, 200);
  out.printf("Raw preview frames: %u\n", static_cast<unsigned>(preview));
  const size_t show = preview < 4 ? preview : 4;
  for (size_t i = 0; i < show; ++i) {
    out.printf("  frame %u  slot0=0x%08lX  slot1=0x%08lX\n", static_cast<unsigned>(i),
               static_cast<unsigned long>(static_cast<uint32_t>(slot0[i])),
               static_cast<unsigned long>(static_cast<uint32_t>(slot1[i])));
  }

  Meter slotMeters[2];
  slotMeters[0].reset();
  slotMeters[1].reset();
  const uint32_t started = millis();
  bool aborted = false;
  while (millis() - started < durationMs) {
    if (consumeStop()) {
      aborted = true;
      break;
    }
    int32_t left = 0;
    int32_t right = 0;
    if (microphone_.readRawFrames(&left, &right, 1, 50) == 0) {
      continue;
    }
    slotMeters[0].add(pcm16FromI2sSlot(left, microphone_.shift()));
    slotMeters[1].add(pcm16FromI2sSlot(right, microphone_.shift()));
  }
  microphone_.uninstall();

  const Level levels[2] = {slotMeters[0].finish(), slotMeters[1].finish()};
  for (int slot = 0; slot < 2; ++slot) {
    out.printf("Slot %d  samples=%u  peak=%d  rms=%ld  dc=%ld  dBFS=%.1f  clips=%u%s\n",
               slot, static_cast<unsigned>(levels[slot].samples), levels[slot].peak,
               static_cast<long>(levels[slot].rms), static_cast<long>(levels[slot].dc),
               dbfsFromRms(levels[slot].rms), static_cast<unsigned>(levels[slot].clips),
               slot == microphone_.slot() ? "  [selected]" : "");
  }
  if (aborted) {
    out.println("MIC_TEST aborted.");
  }
  const Level& selected = levels[microphone_.slot()];
  if (selected.samples == 0) {
    out.println("No samples. Check SCK/WS/SD wiring, 3.3 V, GND, and that CHIPEN is high on the module.");
  } else if (selected.rms < 20 && levels[1 - microphone_.slot()].rms < 20) {
    out.println("Both slots are near zero. The microphone is clocking but not producing audio, or SD is stuck.");
  } else if (levels[1 - microphone_.slot()].rms > selected.rms * 4 && levels[1 - microphone_.slot()].rms > 40) {
    out.printf("The other slot is louder. Try MIC_SLOT %d and repeat MIC_TEST.\n", 1 - microphone_.slot());
  } else if (selected.rms > 2000 && levels[1 - microphone_.slot()].rms > selected.rms / 2) {
    out.println("Both slots are hot. Inspect the raw words and add the 100k pulldown on SD if the low bits are noise.");
  } else {
    out.println("Selected slot has energy. Speak during MIC_TEST and confirm rms rises.");
  }
  out.println("GPIO 34 has no internal pulldown. If both slots look like noise, add the datasheet 100k SD pulldown.");
  busy_ = false;
  return !aborted && selected.samples > 0;
}

bool AudioManager::speakerTest(uint32_t frequencyHz, uint32_t durationMs, Print& out) {
  if (busy_) {
    out.println("Audio is busy.");
    return false;
  }
  if (frequencyHz < 50 || frequencyHz > 4000) {
    out.println("Tone frequency must be 50 to 4000 Hz.");
    return false;
  }
  if (durationMs < kMinCaptureMs) {
    durationMs = kMinCaptureMs;
  }
  if (durationMs > 5000) {
    durationMs = 5000;
  }
  busy_ = true;
  stopRequested_ = false;
  if (!prepareSpeaker(out)) {
    busy_ = false;
    return false;
  }

  const size_t total = static_cast<size_t>((static_cast<uint64_t>(durationMs) * kSampleRateHz) / 1000);
  const size_t fade = static_cast<size_t>((static_cast<uint64_t>(kToneFadeMs) * kSampleRateHz) / 1000);
  uint16_t phase = 0;
  const uint16_t step = tonePhaseStep(frequencyHz, kSampleRateHz);
  size_t done = 0;
  uint32_t clips = 0;
  bool aborted = false;
  while (done < total) {
    if (consumeStop()) {
      aborted = true;
      break;
    }
    int16_t chunk[128];
    size_t count = total - done;
    if (count > 128) {
      count = 128;
    }
    renderTone(chunk, count, &phase, step);
    for (size_t i = 0; i < count; ++i) {
      const size_t index = done + i;
      uint32_t gain = 1000;
      if (fade > 0 && index < fade) {
        gain = static_cast<uint32_t>((index * 1000) / fade);
      } else if (fade > 0 && index + fade > total) {
        gain = static_cast<uint32_t>(((total - index) * 1000) / fade);
      }
      chunk[i] = saturate16(static_cast<int32_t>(chunk[i]) * static_cast<int32_t>(gain) / 1000);
    }
    const SpeakerWrite wrote = speaker_.writeMono(chunk, count, volume_);
    clips += wrote.clips;
    if (!wrote.ok) {
      out.printf("Speaker write failed: %s\n", speaker_.lastError());
      speaker_.uninstall();
      busy_ = false;
      return false;
    }
    done += count;
  }
  speaker_.uninstall();
  out.printf("Speaker test wrote %u samples at %u Hz, volume %u%%, rail samples %u.%s\n",
             static_cast<unsigned>(done), static_cast<unsigned>(frequencyHz),
             static_cast<unsigned>(volume_), static_cast<unsigned>(clips),
             aborted ? " Aborted." : "");
  out.println("Clocks are stopped and BCLK, LRCLK, and DIN are held low.");
  busy_ = false;
  return !aborted;
}

bool AudioManager::record(uint32_t durationMs, Print& out) {
  if (busy_) {
    out.println("Audio is busy.");
    return false;
  }
  if (durationMs < kMinCaptureMs || durationMs > kMaxCaptureMs) {
    out.printf("RECORD duration must be %u to %u ms.\n", static_cast<unsigned>(kMinCaptureMs),
               static_cast<unsigned>(kMaxCaptureMs));
    return false;
  }
  const size_t samples = static_cast<size_t>((static_cast<uint64_t>(durationMs) * kSampleRateHz) / 1000);
  const size_t bytes = samples * sizeof(int16_t);
  if (ESP.getFreeHeap() < bytes + 24576 && !psramFound()) {
    out.printf("Not enough internal RAM for %u bytes. Shorten RECORD or free Wi-Fi.\n",
               static_cast<unsigned>(bytes));
    return false;
  }

  busy_ = true;
  capturing_ = true;
  stopRequested_ = false;
  releaseRecording();
  uint32_t caps = MALLOC_CAP_8BIT;
  if (psramFound()) {
    caps = MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT;
  }
  recording_ = static_cast<int16_t*>(heap_caps_malloc(bytes, caps));
  if (recording_ == nullptr && psramFound()) {
    recording_ = static_cast<int16_t*>(heap_caps_malloc(bytes, MALLOC_CAP_8BIT));
  }
  if (recording_ == nullptr) {
    out.println("Recording allocation failed.");
    capturing_ = false;
    busy_ = false;
    return false;
  }
  recordingCapacity_ = samples;
  if (!prepareMicrophone(out)) {
    releaseRecording();
    capturing_ = false;
    busy_ = false;
    return false;
  }

  size_t stored = 0;
  bool aborted = false;
  while (stored < samples) {
    if (consumeStop()) {
      aborted = true;
      break;
    }
    const size_t chunk = samples - stored > 256 ? 256 : samples - stored;
    const size_t got = microphone_.readPcm(recording_ + stored, chunk, 200);
    if (got == 0) {
      out.printf("Microphone read stalled: %s\n", microphone_.lastError());
      break;
    }
    stored += got;
  }
  microphone_.uninstall();
  recordingSamples_ = stored;
  Meter meter;
  meter.reset();
  for (size_t i = 0; i < stored; ++i) {
    meter.add(recording_[i]);
  }
  const Level level = meter.finish();
  out.printf("Recorded %u samples (%.2f s). peak=%d rms=%ld dBFS=%.1f dc=%ld%s\n",
             static_cast<unsigned>(stored), static_cast<double>(stored) / kSampleRateHz, level.peak,
             static_cast<long>(level.rms), dbfsFromRms(level.rms), static_cast<long>(level.dc),
             aborted ? " (aborted)" : "");
  capturing_ = false;
  busy_ = false;
  return stored > 0;
}

bool AudioManager::playback(Print& out) {
  if (busy_) {
    out.println("Audio is busy.");
    return false;
  }
  if (recording_ == nullptr || recordingSamples_ == 0) {
    out.println("No recording. Use RECORD first.");
    return false;
  }
  busy_ = true;
  stopRequested_ = false;
  if (!prepareSpeaker(out)) {
    busy_ = false;
    return false;
  }
  size_t done = 0;
  bool aborted = false;
  while (done < recordingSamples_) {
    if (consumeStop()) {
      aborted = true;
      break;
    }
    const size_t chunk = recordingSamples_ - done > 256 ? 256 : recordingSamples_ - done;
    const SpeakerWrite wrote = speaker_.writeMono(recording_ + done, chunk, volume_);
    if (!wrote.ok) {
      out.printf("Playback write failed: %s\n", speaker_.lastError());
      speaker_.uninstall();
      busy_ = false;
      return false;
    }
    done += chunk;
  }
  speaker_.uninstall();
  out.printf("Played %u samples at volume %u%%.%s\n", static_cast<unsigned>(done),
             static_cast<unsigned>(volume_), aborted ? " Aborted." : "");
  busy_ = false;
  return !aborted;
}

bool AudioManager::duplexProbe(Print& out) {
  if (busy_) {
    out.println("Audio is busy.");
    return false;
  }
  if (!ampAcknowledged_) {
    out.println("Speaker is locked. DUPLEX_PROBE needs AMP_ACK because it starts the amplifier clocks.");
    return false;
  }
  busy_ = true;
  stopRequested_ = false;
  speaker_.uninstall();
  microphone_.uninstall();
  const bool speakerOk = speaker_.install();
  const bool micOk = speakerOk && microphone_.install();
  uint32_t rms = 0;
  if (!speakerOk) {
    std::snprintf(duplexReport_, sizeof(duplexReport_), "speaker install failed: %s", speaker_.lastError());
  } else if (!micOk) {
    std::snprintf(duplexReport_, sizeof(duplexReport_), "mic install failed while speaker ran: %s",
                  microphone_.lastError());
  } else {
    Meter meter;
    meter.reset();
    const uint32_t started = millis();
    while (millis() - started < 300) {
      int16_t silence[64] = {};
      speaker_.writeMono(silence, 64, 0);
      int32_t slot0 = 0;
      int32_t slot1 = 0;
      if (microphone_.readRawFrames(&slot0, &slot1, 1, 20) == 1) {
        const int32_t raw = microphone_.slot() == 1 ? slot1 : slot0;
        meter.add(pcm16FromI2sSlot(raw, microphone_.shift()));
      }
      if (consumeStop()) {
        break;
      }
    }
    rms = static_cast<uint32_t>(meter.finish().rms);
    std::snprintf(duplexReport_, sizeof(duplexReport_),
                  "both drivers stayed up for 300 ms, mic rms %u. Not a sound-quality result.",
                  static_cast<unsigned>(rms));
  }
  microphone_.uninstall();
  speaker_.uninstall();
  out.println(duplexReport_);
  out.println("Full-duplex audio stays off the normal path until this probe is clean on the bench.");
  busy_ = false;
  return speakerOk && micOk;
}

void AudioManager::stop(Print& out) {
  stopRequested_ = true;
  downlinkArmed_ = false;
  downlinkEnding_ = false;
  captureRequestMs_ = 0;
  microphone_.uninstall();
  speaker_.uninstall();
  downlinkCount_ = 0;
  downlinkHead_ = 0;
  out.println("Stopped. Microphone clocks and amplifier lines are held low.");
}

void AudioManager::printStatus(Print& out) const {
  out.printf("Firmware %s\n", kFirmwareVersion);
  out.printf("Chip %s rev %d, %u MHz, flash %u bytes, psram %u bytes\n", ESP.getChipModel(),
             ESP.getChipRevision(), static_cast<unsigned>(ESP.getCpuFreqMHz()),
             static_cast<unsigned>(ESP.getFlashChipSize()), static_cast<unsigned>(ESP.getPsramSize()));
  out.printf("Heap free %u, min %u\n", static_cast<unsigned>(ESP.getFreeHeap()),
             static_cast<unsigned>(ESP.getMinFreeHeap()));
  if (strcmp(ESP.getChipModel(), "ESP32") != 0) {
    out.println("This wiring uses GPIO 22 and GPIO 25. Those pins are not on ESP32-S3/C3. Stop if the chip is not ESP32.");
  }
  out.printf("Amp pins BCLK %d, LRC %d, DIN %d. Mic pins SCK %d, WS %d, SD %d.\n", kAmpBclkPin,
             kAmpLrclkPin, kAmpDinPin, kMicSckPin, kMicWsPin, kMicSdPin);
  out.printf("Rate %u Hz. Mic BCLK %u. Speaker BCLK %u. APLL off on both ports.\n",
             static_cast<unsigned>(kSampleRateHz), static_cast<unsigned>(kMicBclkHz),
             static_cast<unsigned>(kSpeakerBclkHz));
  out.printf("Volume %u%%. Amp acknowledged: %s. Mic slot %d shift %u.\n", static_cast<unsigned>(volume_),
             ampAcknowledged_ ? "yes" : "no", microphone_.slot(),
             static_cast<unsigned>(microphone_.shift()));
  out.printf("Mic driver: %s. Speaker driver: %s.\n", microphone_.installed() ? "installed" : "stopped",
             speaker_.installed() ? "installed" : "stopped");
  out.printf("Recording %u samples. Downlink armed: %s, queued %u, drops %u.\n",
             static_cast<unsigned>(recordingSamples_), downlinkArmed_ ? "yes" : "no",
             static_cast<unsigned>(downlinkCount_), static_cast<unsigned>(downlinkDrops_));
  out.printf("Duplex probe: %s\n", duplexReport_);
  if (microphone_.lastError()[0] != '\0') {
    out.printf("Last microphone error: %s\n", microphone_.lastError());
  }
  if (speaker_.lastError()[0] != '\0') {
    out.printf("Last speaker error: %s\n", speaker_.lastError());
  }
}

void AudioManager::requestCapture(uint32_t durationMs, bool uplinkAfter) {
  if (durationMs < kMinCaptureMs) {
    durationMs = kMinCaptureMs;
  }
  if (durationMs > kMaxCaptureMs) {
    durationMs = kMaxCaptureMs;
  }
  captureRequestMs_ = durationMs;
  uplinkAfterCapture_ = uplinkAfter;
}

bool AudioManager::beginDownlink(const char** reason) {
  if (!ampAcknowledged_) {
    if (reason != nullptr) {
      *reason = "amp_power_unacked";
    }
    return false;
  }
  if (capturing_ || busy_) {
    if (reason != nullptr) {
      *reason = "busy";
    }
    return false;
  }
  downlinkArmed_ = true;
  downlinkEnding_ = false;
  downlinkIdleMs_ = millis();
  return true;
}

void AudioManager::endDownlink() {
  if (downlinkArmed_) {
    downlinkEnding_ = true;
  }
}

bool AudioManager::pushDownlink(const int16_t* samples, size_t count) {
  if (!downlinkArmed_ || downlinkEnding_ || capturing_ || samples == nullptr) {
    ++downlinkDrops_;
    return false;
  }
  for (size_t i = 0; i < count; ++i) {
    if (downlinkCount_ >= kPlaybackRingSamples) {
      ++downlinkDrops_;
      return false;
    }
    const size_t index = (downlinkHead_ + downlinkCount_) % kPlaybackRingSamples;
    downlink_[index] = samples[i];
    ++downlinkCount_;
  }
  downlinkIdleMs_ = millis();
  return true;
}

void AudioManager::drainDownlink() {
  if (!downlinkArmed_ || capturing_ || busy_) {
    return;
  }
  if (downlinkCount_ == 0) {
    if (speaker_.installed() && millis() - downlinkIdleMs_ > 400) {
      speaker_.writeSilence(64);
      downlinkIdleMs_ = millis();
    }
    return;
  }
  if (!speaker_.installed()) {
    if (!speaker_.install()) {
      downlinkArmed_ = false;
      return;
    }
  }
  int16_t chunk[128];
  while (downlinkCount_ > 0) {
    size_t count = downlinkCount_ > 128 ? 128 : downlinkCount_;
    for (size_t i = 0; i < count; ++i) {
      chunk[i] = downlink_[downlinkHead_];
      downlinkHead_ = (downlinkHead_ + 1) % kPlaybackRingSamples;
      --downlinkCount_;
    }
    const SpeakerWrite wrote = speaker_.writeMono(chunk, count, volume_);
    if (!wrote.ok) {
      speaker_.uninstall();
      downlinkArmed_ = false;
      return;
    }
    if (count == 128 && downlinkCount_ > 0) {
      break;
    }
  }
}

void AudioManager::service() {
  if (!busy_ && captureRequestMs_ > 0) {
    const uint32_t ms = captureRequestMs_;
    const bool uplink = uplinkAfterCapture_;
    captureRequestMs_ = 0;
    uplinkAfterCapture_ = false;
    record(ms, Serial);
    if (uplink && uplink_ != nullptr && recordingSamples_ > 0) {
      uplink_(uplinkContext_);
    }
  }
  if (downlinkArmed_ && !busy_) {
    drainDownlink();
    if (downlinkEnding_ && downlinkCount_ == 0) {
      downlinkArmed_ = false;
      downlinkEnding_ = false;
      if (speaker_.installed()) {
        speaker_.uninstall();
      }
    }
  } else if (!downlinkArmed_ && speaker_.installed() && !busy_) {
    speaker_.uninstall();
  }
}
