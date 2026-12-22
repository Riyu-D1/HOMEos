#pragma once

#include <stddef.h>
#include <stdint.h>

#include "config.h"
#include "microphone.h"
#include "speaker.h"

class Print;

class AudioManager {
 public:
  using PollFn = void (*)(void*);

  void begin(uint8_t volumePercent);
  void service();
  void setPoll(PollFn poll, void* context);

  void requestStop();
  bool busy() const { return busy_; }
  bool ampAcknowledged() const { return ampAcknowledged_; }
  void acknowledgeAmplifier();

  uint8_t volumePercent() const { return volume_; }
  bool setVolume(uint8_t percent, bool confirm, const char** reason);

  void setMicShift(uint8_t shift) { microphone_.setShift(shift); }
  void setMicSlot(int slot) { microphone_.setSlot(slot); }
  uint8_t micShift() const { return microphone_.shift(); }
  int micSlot() const { return microphone_.slot(); }

  bool micTest(uint32_t durationMs, Print& out);
  bool speakerTest(uint32_t frequencyHz, uint32_t durationMs, Print& out);
  bool record(uint32_t durationMs, Print& out);
  bool playback(Print& out);
  bool duplexProbe(Print& out);
  void stop(Print& out);
  void printStatus(Print& out) const;

  void requestCapture(uint32_t durationMs, bool uplinkAfter);
  bool beginDownlink(const char** reason);
  void endDownlink();
  bool pushDownlink(const int16_t* samples, size_t count);
  bool capturing() const { return capturing_; }
  bool downlinkArmed() const { return downlinkArmed_; }

  const int16_t* recording() const { return recording_; }
  size_t recordingSamples() const { return recordingSamples_; }
  uint32_t downlinkDrops() const { return downlinkDrops_; }
  const char* lastDuplex() const { return duplexReport_; }

  using UplinkFn = void (*)(void*);
  void setUplink(UplinkFn uplink, void* context);

 private:
  bool prepareMicrophone(Print& out);
  bool prepareSpeaker(Print& out);
  void poll();
  bool consumeStop();
  void drainDownlink();
  void releaseRecording();

  Microphone microphone_;
  Speaker speaker_;
  PollFn poll_ = nullptr;
  void* pollContext_ = nullptr;
  UplinkFn uplink_ = nullptr;
  void* uplinkContext_ = nullptr;

  int16_t downlink_[kPlaybackRingSamples] = {};
  size_t downlinkHead_ = 0;
  size_t downlinkCount_ = 0;
  uint32_t downlinkIdleMs_ = 0;
  uint32_t downlinkDrops_ = 0;
  bool downlinkArmed_ = false;
  bool downlinkEnding_ = false;

  int16_t* recording_ = nullptr;
  size_t recordingSamples_ = 0;
  size_t recordingCapacity_ = 0;

  uint8_t volume_ = kDefaultVolumePercent;
  bool ampAcknowledged_ = false;
  bool busy_ = false;
  bool capturing_ = false;
  volatile bool stopRequested_ = false;
  uint32_t captureRequestMs_ = 0;
  bool uplinkAfterCapture_ = false;
  char duplexReport_[160] = "not run";
};
