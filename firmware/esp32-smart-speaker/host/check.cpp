#include <cmath>
#include <cstdio>
#include <cstring>

#include "audio_dsp.h"
#include "protocol.h"

namespace {
int failures = 0;

void expect(bool condition, const char* name) {
  if (!condition) {
    std::printf("FAIL %s\n", name);
    ++failures;
  }
}
}  // namespace

int main() {
  expect(pcm16FromI2sSlot(0x12345600, 16) == 0x1234, "left aligned positive");
  expect(pcm16FromI2sSlot(static_cast<int32_t>(0x80000000), 16) == static_cast<int16_t>(-32768),
         "left aligned negative full scale");
  expect(pcm16FromI2sSlot(0x7FFFFF00, 16) == 32767, "left aligned positive full scale");
  expect(pcm16FromI2sSlot(0x00123456, 8) == 0x1234, "right aligned 24-bit");
  expect(applyVolume(32767, 8) == 2621, "8 percent of full scale");
  expect(applyVolume(-32768, 0) == 0, "mute");
  expect(applyVolume(1000, 100) == 1000, "unity volume");

  int16_t mono[4] = {1, -2, 3, -4};
  int16_t stereo[8] = {};
  expect(interleaveStereo(mono, 4, stereo) == 8, "stereo count");
  expect(stereo[0] == 1 && stereo[1] == 1 && stereo[6] == -4 && stereo[7] == -4, "stereo copy");

  Meter meter;
  meter.reset();
  meter.add(0);
  meter.add(1000);
  meter.add(-1000);
  const Level level = meter.finish();
  expect(level.samples == 3, "meter count");
  expect(level.dc == 0, "meter dc");
  expect(level.peak == 1000, "meter peak");
  expect(level.rms > 800 && level.rms < 820, "meter rms");

  uint16_t phase = 0;
  const uint16_t step = tonePhaseStep(440, 16000);
  int16_t tone[16000];
  renderTone(tone, 16000, &phase, step);
  int crossings = 0;
  int64_t sum = 0;
  for (int i = 1; i < 16000; ++i) {
    sum += tone[i];
    if ((tone[i - 1] < 0 && tone[i] >= 0) || (tone[i - 1] >= 0 && tone[i] < 0)) {
      ++crossings;
    }
  }
  expect(crossings > 860 && crossings < 900, "440 Hz crossings");
  const int64_t mean = sum / 16000;
  expect((mean < 0 ? -mean : mean) < 50, "tone dc");
  expect(kMicBclkHz == 1024000u && kSpeakerBclkHz == 512000u, "clocks");

  const char* volumeJson = "{\"type\":\"set_volume\",\"percent\":40,\"confirm\":true}";
  ControlMessage message;
  expect(parseControlMessage(volumeJson, std::strlen(volumeJson), &message), "parse volume");
  expect(message.type == ControlType::SetVolume && message.percent == 40 && message.confirm, "volume fields");

  const char* playJson =
      "{ \"type\" : \"play_start\", \"sample_rate\" : 16000, \"format\" : \"s16le\", \"channels\" : 1 }";
  expect(parseControlMessage(playJson, std::strlen(playJson), &message), "parse play");
  expect(message.type == ControlType::PlayStart && message.sampleRate == 16000 &&
             std::strcmp(message.format, "s16le") == 0 && message.channels == 1,
         "play fields");

  const char* captureJson = "{\"type\":\"capture\",\"duration_ms\":1500}";
  expect(parseControlMessage(captureJson, std::strlen(captureJson), &message), "parse capture");
  expect(message.type == ControlType::Capture && message.durationMs == 1500 && !message.confirm, "capture fields");

  expect(!parseControlMessage("{\"percent\":1}", 13, &message), "reject missing type");

  char buffer[384];
  HelloFields hello{"0.1.0", "AA:BB:CC:DD:EE:FF", "ESP32", 8, false, 0, 16};
  const size_t helloLength = writeHello(buffer, sizeof(buffer), hello);
  expect(helloLength > 0 && std::strstr(buffer, "\"duplex\":\"half\"") != nullptr, "hello");
  expect(std::strstr(buffer, "\"amp_acked\":false") != nullptr, "hello locked");

  expect(writeError(buffer, sizeof(buffer), "amp_power_unacked", "locked") > 0, "error");
  expect(std::strstr(buffer, "amp_power_unacked") != nullptr, "error code");
  expect(writeAudioStart(buffer, sizeof(buffer), "uplink", 32000) > 0, "audio start");
  expect(std::strstr(buffer, "\"samples\":32000") != nullptr, "audio samples");

  if (failures == 0) {
    std::printf("host checks passed\n");
    return 0;
  }
  std::printf("%d host checks failed\n", failures);
  return 1;
}
