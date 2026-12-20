#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>

#include "driver/i2s_std.h"
#include "esp_a2dp_api.h"
#include "esp_avrc_api.h"
#include "esp_bt.h"
#include "esp_bt_main.h"
#include "esp_gap_bt_api.h"
#include "esp_hf_client_api.h"
#include "esp_log.h"
#include "esp_system.h"
#include "freertos/FreeRTOS.h"
#include "freertos/ringbuf.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "nvs_flash.h"
#include "sdkconfig.h"

#include "config.h"

#if !CONFIG_BT_A2DP_ENABLE || !CONFIG_BT_HFP_CLIENT_ENABLE || \
    !CONFIG_BT_HFP_AUDIO_DATA_PATH_HCI || !CONFIG_BT_HFP_WBS_ENABLE
#error "Speakerphone requires A2DP, HFP HF, HCI SCO and wideband speech"
#endif

namespace {
constexpr char kTag[] = "HOMEos";
constexpr char kDeviceName[] = "HOMEos Mini";
constexpr uint32_t kDefaultMediaRate = 44100;
constexpr float kMediaHeadroomGain = 0.75f;
constexpr size_t kMediaBufferBytes = 48 * 1024;
constexpr size_t kMediaPrefillBytes = 16 * 1024;
constexpr size_t kCallBufferBytes = 1024;
constexpr size_t kMediaDmaCount = 8;
constexpr size_t kMediaDmaFrames = 256;
constexpr size_t kCallDmaCount = 4;
constexpr size_t kCallDmaFrames = 64;
constexpr size_t kMicFrames = 64;
constexpr size_t kMicRingSamples = 512;
constexpr size_t kMicDmaCount = 4;

enum class Source { Idle, Media, Call };

struct Route {
  Source source;
  uint32_t rate;
  size_t channels;
  uint32_t generation;
};

i2s_chan_handle_t speaker = nullptr;
i2s_chan_handle_t microphone = nullptr;
RingbufHandle_t mediaBuffer = nullptr;
RingbufHandle_t callBuffer = nullptr;
SemaphoreHandle_t bufferLock = nullptr;
uint32_t bufferGeneration = 0;  // Accessed with bufferLock held.
std::atomic<uint32_t> mediaDroppedBytes{0};
std::atomic<uint32_t> callDroppedBytes{0};

// Bluetooth callbacks and the audio tasks run independently. A generation
// change flushes the playback buffers before accepting PCM for a new route.
portMUX_TYPE audioLock = portMUX_INITIALIZER_UNLOCKED;
Route desiredRoute{Source::Idle, kDefaultMediaRate, 2, 1};
int16_t micRing[kMicRingSamples];
size_t micRead = 0;
size_t micCount = 0;

// Profile control events are serialized by Bluedroid's callback task.
uint32_t mediaRate = kDefaultMediaRate;
bool mediaStreaming = false;
uint32_t callRate = 0;
size_t mediaChannels = 2;
esp_a2d_connection_state_t a2dpConnection = ESP_A2D_CONNECTION_STATE_DISCONNECTED;
esp_hf_client_connection_state_t hfpConnection = ESP_HF_CLIENT_CONNECTION_STATE_DISCONNECTED;
bool profilesReady = false;
bool scansEnabled = false;
bool scanModeKnown = false;
std::atomic<unsigned> callVolume{8};    // HFP gain range is 0–15.
std::atomic<unsigned> microphoneGain{15};

Route getRoute() {
  portENTER_CRITICAL(&audioLock);
  const Route route = desiredRoute;
  portEXIT_CRITICAL(&audioLock);
  return route;
}

void updateRoute() {
  const Source source = callRate ? Source::Call : (mediaStreaming ? Source::Media : Source::Idle);
  const uint32_t rate = callRate ? callRate : mediaRate;
  const size_t channels = callRate ? 1 : mediaChannels;
  portENTER_CRITICAL(&audioLock);
  if (desiredRoute.source != source || desiredRoute.rate != rate || desiredRoute.channels != channels) {
    desiredRoute = {source, rate, channels, desiredRoute.generation + 1};
    micRead = 0;
    micCount = 0;
  }
  portEXIT_CRITICAL(&audioLock);
}

const char* sourceName(Source source) {
  switch (source) {
    case Source::Media: return "A2DP media";
    case Source::Call: return "HFP call";
    case Source::Idle: return "idle";
  }
  return "unknown";
}

// ESP-IDF supplies signed little-endian PCM in both Bluetooth data callbacks.
int16_t readSample(const uint8_t* data) {
  int16_t sample;
  std::memcpy(&sample, data, sizeof(sample));
  return sample;
}

void enqueuePlayback(Source source, const uint8_t* data, size_t bytes) {
  // Copy the decoder's PCM directly into the byte buffer. No audio arrays,
  // heap allocations, DSP, or waits on the Bluetooth callback stack.
  if (xSemaphoreTake(bufferLock, 0) != pdTRUE) return;
  size_t dropped = 0;
  const Route route = getRoute();
  if (route.source == source && route.generation == bufferGeneration) {
    RingbufHandle_t buffer = source == Source::Media ? mediaBuffer : callBuffer;
    const size_t frameBytes = route.channels * sizeof(int16_t);
    bytes -= bytes % frameBytes;
    const size_t available = std::min(bytes, xRingbufferGetCurFreeSize(buffer));
    const size_t aligned = available - available % frameBytes;
    const bool sent = aligned != 0 && xRingbufferSend(buffer, data, aligned, 0) == pdTRUE;
    dropped = bytes - (sent ? aligned : 0);
  }
  xSemaphoreGive(bufferLock);
  if (dropped) {
    auto& counter = source == Source::Media ? mediaDroppedBytes : callDroppedBytes;
    counter.fetch_add(dropped);
  }
}

void onMediaData(const uint8_t* data, uint32_t bytes) {
  enqueuePlayback(Source::Media, data, bytes);
}

void onCallData(const uint8_t* data, uint32_t bytes) {
  if (getRoute().source == Source::Call) {
    enqueuePlayback(Source::Call, data, bytes);
    // Ask the SCO transport for an uplink packet on each incoming packet.
    esp_hf_client_outgoing_data_ready();
  }
}

void storeMicrophone(const int32_t* raw, size_t frames, uint32_t generation) {
  portENTER_CRITICAL(&audioLock);
  if (desiredRoute.source == Source::Call && desiredRoute.generation == generation) {
    for (size_t i = 0; i < frames; ++i) {
      if (micCount == kMicRingSamples) {
        micRead = (micRead + 1) % kMicRingSamples;
        --micCount;
      }
      // INMP441 sends 24-bit left-justified samples in a 32-bit left slot.
      micRing[(micRead + micCount) % kMicRingSamples] = static_cast<int16_t>(raw[2 * i] >> 16);
      ++micCount;
    }
  }
  portEXIT_CRITICAL(&audioLock);
}

uint32_t onMicrophoneRequest(uint8_t* data, uint32_t bytes) {
  std::memset(data, 0, bytes);  // Silence for underrun, failed mic, or a route change.
  const unsigned gain = microphoneGain.load();
  portENTER_CRITICAL(&audioLock);
  if (desiredRoute.source == Source::Call) {
    const size_t samples = std::min(static_cast<size_t>(bytes / sizeof(int16_t)), micCount);
    for (size_t i = 0; i < samples; ++i) {
      const int16_t sample = static_cast<int16_t>(static_cast<int32_t>(micRing[micRead]) * static_cast<int>(gain) / 15);
      std::memcpy(data + i * sizeof(sample), &sample, sizeof(sample));
      micRead = (micRead + 1) % kMicRingSamples;
    }
    micCount -= samples;
  }
  portEXIT_CRITICAL(&audioLock);
  return bytes;
}

// Normalized coefficients and transposed direct-form II state. All filter
// and gain processing runs exclusively on the Core 1 playback task.
struct Biquad {
  float b0 = 1.0f, b1 = 0.0f, b2 = 0.0f, a1 = 0.0f, a2 = 0.0f;
  float z1 = 0.0f, z2 = 0.0f;

  void configure(float numerator0, float numerator1, float numerator2,
                 float denominator0, float denominator1, float denominator2) {
    const float norm = 1.0f / denominator0;
    b0 = numerator0 * norm;
    b1 = numerator1 * norm;
    b2 = numerator2 * norm;
    a1 = denominator1 * norm;
    a2 = denominator2 * norm;
    z1 = z2 = 0.0f;
  }

  float process(float sample) {
    const float result = b0 * sample + z1;
    z1 = b1 * sample - a1 * result + z2;
    z2 = b2 * sample - a2 * result;
    return result;
  }
};

struct PlaybackDsp {
  Biquad highPass, lowPeak, highShelf;
  float gain = 0.0f;
  float targetGain = 0.0f;
  float gainStep = 0.0f;
  size_t rampRemaining = 0;
  uint32_t rate = kDefaultMediaRate;

  void reset(uint32_t sampleRate, bool media) {
    rate = sampleRate;
    gain = targetGain = gainStep = 0.0f;
    rampRemaining = 0;
    if (!media) return;

    constexpr float twoPi = 6.28318530718f;
    // 85 Hz second-order Butterworth high-pass (Q = 1/sqrt(2)).
    float w = twoPi * 85.0f / rate;
    float c = cosf(w);
    float alpha = sinf(w) / (2.0f * 0.70710678f);
    highPass.configure((1.0f + c) / 2.0f, -(1.0f + c), (1.0f + c) / 2.0f,
                       1.0f + alpha, -2.0f * c, 1.0f - alpha);

    // RBJ peaking EQ: +3 dB, 130 Hz, Q = 1.0.
    w = twoPi * 130.0f / rate;
    c = cosf(w);
    alpha = sinf(w) / 2.0f;
    float a = powf(10.0f, 3.0f / 40.0f);
    lowPeak.configure(1.0f + alpha * a, -2.0f * c, 1.0f - alpha * a,
                      1.0f + alpha / a, -2.0f * c, 1.0f - alpha / a);

    // RBJ high-shelf: +2 dB, 3.5 kHz, Q = 0.7.
    w = twoPi * 3500.0f / rate;
    c = cosf(w);
    alpha = sinf(w) / (2.0f * 0.7f);
    a = powf(10.0f, 2.0f / 40.0f);
    const float beta = 2.0f * sqrtf(a) * alpha;
    highShelf.configure(a * ((a + 1.0f) + (a - 1.0f) * c + beta),
                        -2.0f * a * ((a - 1.0f) + (a + 1.0f) * c),
                        a * ((a + 1.0f) + (a - 1.0f) * c - beta),
                        (a + 1.0f) - (a - 1.0f) * c + beta,
                        2.0f * ((a - 1.0f) - (a + 1.0f) * c),
                        (a + 1.0f) - (a - 1.0f) * c - beta);
  }

  void setVolume(Source source) {
    const float level = source == Source::Call
                            ? powf(callVolume.load() / 15.0f, 2.0f)
                            : kMediaHeadroomGain;  // Media volume is applied by the A2DP source.
    if (level != targetGain) {
      targetGain = level;
      rampRemaining = std::max<uint32_t>(1, rate * 15 / 1000);
      gainStep = (targetGain - gain) / rampRemaining;
    }
  }

  int16_t process(float sample, bool media) {
    if (media) sample = highShelf.process(lowPeak.process(highPass.process(sample)));
    if (rampRemaining) {
      gain += gainStep;
      if (--rampRemaining == 0) gain = targetGain;
    }
    sample *= gain;
    // Unity slope at the knee, smoothly approaching full scale without clipping.
    constexpr float knee = 0.85f;
    const float magnitude = fabsf(sample);
    if (magnitude > knee) {
      sample = copysignf(knee + (1.0f - knee) * tanhf((magnitude - knee) / (1.0f - knee)), sample);
    }
    return static_cast<int16_t>(sample * 32767.0f);
  }

  int16_t processFrame(const uint8_t* pcm, size_t channels, bool media) {
    const float left = readSample(pcm) / 32768.0f;
    const float right = channels == 2 ? readSample(pcm + sizeof(int16_t)) / 32768.0f : left;
    return process(0.5f * (left + right), media);
  }
};

esp_err_t initSpeaker(const Route& route) {
  const bool call = route.source == Source::Call;
  i2s_chan_config_t channel = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_0, I2S_ROLE_MASTER);
  channel.dma_desc_num = call ? kCallDmaCount : kMediaDmaCount;
  channel.dma_frame_num = call ? kCallDmaFrames : kMediaDmaFrames;
  channel.auto_clear = true;
  esp_err_t result = i2s_new_channel(&channel, &speaker, nullptr);
  if (result != ESP_OK) return result;

  i2s_std_config_t config{};
  config.clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG(route.rate);
  config.clk_cfg.clk_src = I2S_CLK_SRC_DEFAULT;
  config.slot_cfg = I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO);
  config.gpio_cfg.mclk = I2S_GPIO_UNUSED;
  config.gpio_cfg.bclk = static_cast<gpio_num_t>(kAmpBclkPin);
  config.gpio_cfg.ws = static_cast<gpio_num_t>(kAmpLrclkPin);
  config.gpio_cfg.dout = static_cast<gpio_num_t>(kAmpDinPin);
  config.gpio_cfg.din = I2S_GPIO_UNUSED;
  result = i2s_channel_init_std_mode(speaker, &config);
  if (result != ESP_OK) {
    i2s_del_channel(speaker);
    speaker = nullptr;
  }
  return result;
}

esp_err_t initMicrophone() {
  i2s_chan_config_t channel = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_1, I2S_ROLE_MASTER);
  channel.dma_desc_num = kMicDmaCount;
  channel.dma_frame_num = kMicFrames;
  esp_err_t result = i2s_new_channel(&channel, nullptr, &microphone);
  if (result != ESP_OK) return result;

  i2s_std_config_t config{};
  config.clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG(16000);
  config.slot_cfg = I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_32BIT, I2S_SLOT_MODE_STEREO);
  config.gpio_cfg.mclk = I2S_GPIO_UNUSED;
  config.gpio_cfg.bclk = static_cast<gpio_num_t>(kMicSckPin);
  config.gpio_cfg.ws = static_cast<gpio_num_t>(kMicWsPin);
  config.gpio_cfg.dout = I2S_GPIO_UNUSED;
  config.gpio_cfg.din = static_cast<gpio_num_t>(kMicSdPin);
  result = i2s_channel_init_std_mode(microphone, &config);
  if (result != ESP_OK) {
    i2s_del_channel(microphone);
    microphone = nullptr;
  }
  return result;
}

// Only the playback task touches I2S0 at runtime. Recreate the channel when
// switching to/from SCO because DMA sizing is fixed at channel creation.
esp_err_t switchSpeakerRate(const Route& route, bool& enabled, bool& callDma) {
  const bool call = route.source == Source::Call;
  if (enabled) {
    const esp_err_t result = i2s_channel_disable(speaker);
    if (result != ESP_OK) return result;
    enabled = false;
  }

  if (speaker && call != callDma) {
    const esp_err_t result = i2s_del_channel(speaker);
    if (result != ESP_OK) return result;
    speaker = nullptr;
  }
  esp_err_t result;
  if (!speaker) {
    result = initSpeaker(route);
    if (result != ESP_OK) return result;
    callDma = call;
  } else {
    i2s_std_clk_config_t clock = I2S_STD_CLK_DEFAULT_CONFIG(route.rate);
    clock.clk_src = I2S_CLK_SRC_DEFAULT;
    result = i2s_channel_reconfig_std_clock(speaker, &clock);
    if (result != ESP_OK) return result;
  }

  // Replace any buffered audio from the previous stream with silence before
  // restarting the clocks. The TX driver also clears DMA on underrun.
  static constexpr int16_t silence[kMediaDmaFrames * 2] = {};
  const size_t count = call ? kCallDmaCount : kMediaDmaCount;
  const size_t bytes = (call ? kCallDmaFrames : kMediaDmaFrames) * 2 * sizeof(int16_t);
  for (size_t i = 0; i < count; ++i) {
    size_t loaded = 0;
    result = i2s_channel_preload_data(speaker, silence, bytes, &loaded);
    if (result != ESP_OK) return result;
  }
  result = i2s_channel_enable(speaker);
  enabled = result == ESP_OK;
  return result;
}

void drainPlaybackBuffer(RingbufHandle_t buffer, size_t capacity) {
  size_t bytes = 0;
  while (void* item = xRingbufferReceiveUpTo(buffer, &bytes, 0, capacity)) {
    vRingbufferReturnItem(buffer, item);
  }
}

void preparePlaybackBuffers(uint32_t generation) {
  // Close the generation gate after any in-flight copy finishes. Producers
  // will skip the old buffers while the playback task drains them unlocked.
  xSemaphoreTake(bufferLock, portMAX_DELAY);
  bufferGeneration = 0;
  xSemaphoreGive(bufferLock);
  drainPlaybackBuffer(mediaBuffer, kMediaBufferBytes);
  drainPlaybackBuffer(callBuffer, kCallBufferBytes);
  xSemaphoreTake(bufferLock, portMAX_DELAY);
  bufferGeneration = generation;
  xSemaphoreGive(bufferLock);
}

void playbackTask(void*) {
  bool enabled = false;
  bool callDma = false;
  bool prefilling = true;
  bool mediaBufferEmpty = false;
  uint32_t generation = 0;
  uint32_t preparedGeneration = 0;
  uint32_t mediaEmptyEvents = 0;
  uint32_t i2sWriteErrors = 0;
  TickType_t lastReport = xTaskGetTickCount();
  PlaybackDsp dsp;
  int16_t output[kMediaDmaFrames * 2];
  uint8_t partialFrame[2 * sizeof(int16_t)];
  size_t partialBytes = 0;
  for (;;) {
    const Route route = getRoute();
    const TickType_t now = xTaskGetTickCount();
    if (now - lastReport >= pdMS_TO_TICKS(5000)) {
      lastReport = now;
      const uint32_t mediaDrops = mediaDroppedBytes.exchange(0);
      const uint32_t callDrops = callDroppedBytes.exchange(0);
      if (mediaDrops || callDrops || mediaEmptyEvents || i2sWriteErrors) {
        ESP_LOGW(kTag, "Playback (5s): A2DP empty %lu times, A2DP %lu / HFP %lu bytes dropped, I2S write errors %lu",
                 static_cast<unsigned long>(mediaEmptyEvents), static_cast<unsigned long>(mediaDrops),
                 static_cast<unsigned long>(callDrops), static_cast<unsigned long>(i2sWriteErrors));
      }
      mediaEmptyEvents = 0;
      i2sWriteErrors = 0;
    }
    if (preparedGeneration != route.generation) {
      preparePlaybackBuffers(route.generation);
      preparedGeneration = route.generation;
    }
    if (generation != route.generation) {
      const esp_err_t result = switchSpeakerRate(route, enabled, callDma);
      if (result != ESP_OK) {
        ESP_LOGE(kTag, "I2S0 switch failed: %s", esp_err_to_name(result));
        vTaskDelay(pdMS_TO_TICKS(50));
        continue;
      }
      generation = route.generation;
      prefilling = route.source == Source::Media;
      mediaBufferEmpty = false;
      dsp.reset(route.rate, route.source == Source::Media);
      partialBytes = 0;
      ESP_LOGI(kTag, "I2S0 %s: %lu Hz (%s)", sourceName(route.source),
               static_cast<unsigned long>(route.rate), callDma ? "low-latency DMA" : "PLL, 8 x 256 DMA");
    }
    if (route.source == Source::Idle) {
      vTaskDelay(pdMS_TO_TICKS(5));
      continue;
    }

    const bool media = route.source == Source::Media;
    if (media && prefilling) {
      UBaseType_t waiting = 0;
      vRingbufferGetInfo(mediaBuffer, nullptr, nullptr, nullptr, nullptr, &waiting);
      if (waiting < kMediaPrefillBytes) {
        vTaskDelay(pdMS_TO_TICKS(5));
        continue;
      }
      prefilling = false;
      ESP_LOGI(kTag, "A2DP prefill ready: %u bytes", static_cast<unsigned>(waiting));
    }

    RingbufHandle_t buffer = media ? mediaBuffer : callBuffer;
    const size_t frameBytes = route.channels * sizeof(int16_t);
    // Reserve room for the carried bytes when completing a split PCM frame.
    const size_t maxBytes = (media ? kMediaDmaFrames : kCallDmaFrames) * frameBytes - partialBytes;
    size_t received = 0;
    auto* pcm = static_cast<uint8_t*>(xRingbufferReceiveUpTo(buffer, &received, pdMS_TO_TICKS(5), maxBytes));
    if (!pcm) {
      // DMA auto-clear supplies silence if exhausted. Resume immediately on
      // the next PCM bytes, keeping the current filter and gain state.
      if (media && !mediaBufferEmpty) {
        ++mediaEmptyEvents;
        mediaBufferEmpty = true;
      }
      continue;
    }
    mediaBufferEmpty = false;

    dsp.setVolume(route.source);
    size_t frames = 0;
    size_t offset = 0;
    // A byte ring can wrap midway through a PCM frame, especially when the
    // negotiated channel count changes. Preserve the tail for the next read.
    if (partialBytes) {
      const size_t take = std::min(frameBytes - partialBytes, received);
      std::memcpy(partialFrame + partialBytes, pcm, take);
      offset = take;
      partialBytes += take;
      if (partialBytes == frameBytes) {
        output[0] = output[1] = dsp.processFrame(partialFrame, route.channels, media);
        frames = 1;
        partialBytes = 0;
      }
    }
    while (received - offset >= frameBytes) {
      const int16_t sample = dsp.processFrame(pcm + offset, route.channels, media);
      output[2 * frames] = output[2 * frames + 1] = sample;
      ++frames;
      offset += frameBytes;
    }
    if (offset < received) {
      partialBytes = received - offset;
      std::memcpy(partialFrame, pcm + offset, partialBytes);
    }
    // Return the input before the potentially blocking I2S write, so producers
    // can use the whole ring while DMA transmits the processed output.
    vRingbufferReturnItem(buffer, pcm);
    if (getRoute().generation != generation || frames == 0) continue;

    const size_t bytes = frames * 2 * sizeof(int16_t);
    size_t written = 0;
    const esp_err_t result = i2s_channel_write(speaker, output, bytes, &written, 40);
    if (result != ESP_OK || written != bytes) {
      ++i2sWriteErrors;
    }
  }
}

// Only the microphone task touches I2S1. It captures the left slot during
// SCO audio, with the sample rate matching the negotiated voice codec.
void microphoneTask(void*) {
  bool enabled = false;
  uint32_t generation = 0;
  bool readErrorLogged = false;
  int32_t raw[kMicFrames * 2];
  for (;;) {
    const Route route = getRoute();
    if (generation != route.generation) {
      if (enabled) {
        const esp_err_t result = i2s_channel_disable(microphone);
        if (result != ESP_OK) {
          ESP_LOGE(kTag, "I2S1 disable failed: %s", esp_err_to_name(result));
          vTaskDelay(pdMS_TO_TICKS(50));
          continue;
        }
        enabled = false;
      }
      if (route.source == Source::Call) {
        i2s_std_clk_config_t clock = I2S_STD_CLK_DEFAULT_CONFIG(route.rate);
        esp_err_t result = i2s_channel_reconfig_std_clock(microphone, &clock);
        if (result == ESP_OK) result = i2s_channel_enable(microphone);
        if (result != ESP_OK) {
          ESP_LOGE(kTag, "I2S1 start failed, sending silence: %s", esp_err_to_name(result));
          vTaskDelay(pdMS_TO_TICKS(100));
          continue;
        }
        enabled = true;
        readErrorLogged = false;
        ESP_LOGI(kTag, "I2S1 microphone: %lu Hz (left slot)", static_cast<unsigned long>(route.rate));
      }
      generation = route.generation;
    }
    if (!enabled) {
      vTaskDelay(pdMS_TO_TICKS(10));
      continue;
    }
    size_t bytes = 0;
    const esp_err_t result = i2s_channel_read(microphone, raw, sizeof(raw), &bytes, 20);
    if (result == ESP_OK) {
      storeMicrophone(raw, bytes / (2 * sizeof(int32_t)), generation);
      readErrorLogged = false;
    } else {
      portENTER_CRITICAL(&audioLock);
      if (desiredRoute.generation == generation) {
        micRead = 0;
        micCount = 0;
      }
      portEXIT_CRITICAL(&audioLock);
      if (!readErrorLogged) {
        ESP_LOGW(kTag, "I2S1 read failed, sending silence: %s", esp_err_to_name(result));
        readErrorLogged = true;
      }
      vTaskDelay(pdMS_TO_TICKS(5));
    }
  }
}

void updateScanMode() {
  const bool bothDisconnected = a2dpConnection == ESP_A2D_CONNECTION_STATE_DISCONNECTED &&
                                hfpConnection == ESP_HF_CLIENT_CONNECTION_STATE_DISCONNECTED;
  const bool connected = a2dpConnection == ESP_A2D_CONNECTION_STATE_CONNECTED ||
                         hfpConnection == ESP_HF_CLIENT_CONNECTION_STATE_CONNECTED ||
                         hfpConnection == ESP_HF_CLIENT_CONNECTION_STATE_SLC_CONNECTED;
  // Preserve the current scan mode during connecting/disconnecting states.
  // Only reopen inquiry/page scans once both profiles are fully disconnected.
  if (!connected && (!profilesReady || !bothDisconnected)) return;
  if (scanModeKnown && scansEnabled == bothDisconnected) return;

  const esp_err_t result = esp_bt_gap_set_scan_mode(
      bothDisconnected ? ESP_BT_CONNECTABLE : ESP_BT_NON_CONNECTABLE,
      bothDisconnected ? ESP_BT_GENERAL_DISCOVERABLE : ESP_BT_NON_DISCOVERABLE);
  if (result == ESP_OK) {
    scansEnabled = bothDisconnected;
    scanModeKnown = true;
  }
  ESP_LOGI(kTag, "Bluetooth inquiry/page scans %s: %s",
           bothDisconnected ? "enabled" : "disabled", esp_err_to_name(result));
}

void advertiseSpeakerphone() {
  esp_bt_cod_t cod{};
  cod.service = ESP_BT_COD_SRVC_RENDERING | ESP_BT_COD_SRVC_AUDIO | ESP_BT_COD_SRVC_TELEPHONY;
  cod.major = ESP_BT_COD_MAJOR_DEV_AV;
  cod.minor = 0x05;
  const esp_err_t result = esp_bt_gap_set_cod(cod, ESP_BT_SET_COD_ALL);
  ESP_LOGI(kTag, "Class of Device (Audio Loudspeaker / hands-free): %s (%d)", esp_err_to_name(result), result);
  profilesReady = true;
  updateScanMode();
  ESP_LOGI(kTag, "Pair with %s; free heap: %lu bytes", kDeviceName, static_cast<unsigned long>(esp_get_free_heap_size()));
}

void a2dpCallback(esp_a2d_cb_event_t event, esp_a2d_cb_param_t* param) {
  switch (event) {
    case ESP_A2D_PROF_STATE_EVT:
      if (param->a2d_prof_stat.init_state == ESP_A2D_INIT_SUCCESS) {
        // Apply CoD after profile initialization, before becoming discoverable.
        advertiseSpeakerphone();
      }
      break;
    case ESP_A2D_CONNECTION_STATE_EVT: {
      static constexpr const char* names[] = {"disconnected", "connecting", "connected", "disconnecting"};
      const auto state = param->conn_stat.state;
      a2dpConnection = state;
      updateScanMode();
      ESP_LOGI(kTag, "A2DP connection: %s", names[state]);
      if (state == ESP_A2D_CONNECTION_STATE_DISCONNECTED) {
        mediaStreaming = false;
        updateRoute();
      }
      break;
    }
    case ESP_A2D_AUDIO_CFG_EVT:
      if (param->audio_cfg.mcc.type == ESP_A2D_MCT_SBC) {
        const uint8_t sbc = param->audio_cfg.mcc.cie.sbc[0];
        if (sbc & 0x10) mediaRate = 48000;
        else if (sbc & 0x20) mediaRate = 44100;
        else if (sbc & 0x40) mediaRate = 32000;
        else if (sbc & 0x80) mediaRate = 16000;
        mediaChannels = (sbc & 0x08) ? 1 : 2;
        ESP_LOGI(kTag, "A2DP SBC sample rate: %lu Hz, %u channel(s)",
                 static_cast<unsigned long>(mediaRate), static_cast<unsigned>(mediaChannels));
        updateRoute();
      }
      break;
    case ESP_A2D_AUDIO_STATE_EVT: {
      mediaStreaming = param->audio_stat.state == ESP_A2D_AUDIO_STATE_STARTED;
      if (mediaStreaming) updateScanMode();
      ESP_LOGI(kTag, "A2DP audio: %s", mediaStreaming ? "started" : "suspended/stopped");
      updateRoute();
      break;
    }
    default:
      break;
  }
}

void hfpCallback(esp_hf_client_cb_event_t event, esp_hf_client_cb_param_t* param) {
  switch (event) {
    case ESP_HF_CLIENT_CONNECTION_STATE_EVT: {
      static constexpr const char* names[] = {"disconnected", "connecting", "connected", "service level connected", "disconnecting"};
      hfpConnection = param->conn_stat.state;
      updateScanMode();
      ESP_LOGI(kTag, "HFP connection: %s", names[hfpConnection]);
      if (hfpConnection == ESP_HF_CLIENT_CONNECTION_STATE_DISCONNECTED) {
        callRate = 0;
        updateRoute();
      }
      break;
    }
    case ESP_HF_CLIENT_AUDIO_STATE_EVT: {
      static constexpr const char* names[] = {"disconnected", "connecting", "connected (CVSD)", "connected (mSBC)"};
      ESP_LOGI(kTag, "HFP audio: %s", names[param->audio_stat.state]);
      switch (param->audio_stat.state) {
        case ESP_HF_CLIENT_AUDIO_STATE_CONNECTED: callRate = 8000; break;
        case ESP_HF_CLIENT_AUDIO_STATE_CONNECTED_MSBC: callRate = 16000; break;
        case ESP_HF_CLIENT_AUDIO_STATE_DISCONNECTED: callRate = 0; break;
        default: break;
      }
      if (callRate) updateScanMode();
      updateRoute();
      break;
    }
    case ESP_HF_CLIENT_VOLUME_CONTROL_EVT: {
      const unsigned gain = std::clamp(param->volume_control.volume, 0, 15);
      if (param->volume_control.type == ESP_HF_VOLUME_CONTROL_TARGET_SPK) {
        callVolume = gain;
        ESP_LOGI(kTag, "HFP speaker gain: %u/15", gain);
      } else {
        microphoneGain = gain;
      }
      break;
    }
    default:
      break;
  }
}

void avrcTargetCallback(esp_avrc_tg_cb_event_t event, esp_avrc_tg_cb_param_t* param) {
  if (event == ESP_AVRC_TG_CONNECTION_STATE_EVT) {
    ESP_LOGI(kTag, "AVRCP target: %s", param->conn_stat.connected ? "connected" : "disconnected");
  }
}

void avrcControllerCallback(esp_avrc_ct_cb_event_t event, esp_avrc_ct_cb_param_t* param) {
  if (event == ESP_AVRC_CT_CONNECTION_STATE_EVT) {
    ESP_LOGI(kTag, "AVRCP controller: %s", param->conn_stat.connected ? "connected" : "disconnected");
  }
}

void gapCallback(esp_bt_gap_cb_event_t event, esp_bt_gap_cb_param_t* param) {
  switch (event) {
    case ESP_BT_GAP_AUTH_CMPL_EVT:
      ESP_LOGI(kTag, "Bluetooth authentication: %s", param->auth_cmpl.stat == ESP_BT_STATUS_SUCCESS ? "success" : "failed");
      break;
    case ESP_BT_GAP_CFM_REQ_EVT:
      esp_bt_gap_ssp_confirm_reply(param->cfm_req.bda, true);
      break;
    case ESP_BT_GAP_PIN_REQ_EVT: {
      esp_bt_pin_code_t pin{};
      const uint8_t length = param->pin_req.min_16_digit ? 16 : 4;
      std::memset(pin, '0', length);
      esp_bt_gap_pin_reply(param->pin_req.bda, true, length, pin);
      break;
    }
    default:
      break;
  }
}

void startBluetooth() {
  ESP_ERROR_CHECK(esp_bt_controller_mem_release(ESP_BT_MODE_BLE));
  esp_bt_controller_config_t controller = BT_CONTROLLER_INIT_CONFIG_DEFAULT();
  ESP_ERROR_CHECK(esp_bt_controller_init(&controller));
  ESP_ERROR_CHECK(esp_bt_controller_enable(ESP_BT_MODE_CLASSIC_BT));
  const esp_err_t powerResult = esp_bredr_tx_power_set(ESP_PWR_LVL_P9, ESP_PWR_LVL_P9);
  ESP_LOGI(kTag, "Bluetooth Classic TX power (+9 dBm): %s (%d)", esp_err_to_name(powerResult), powerResult);
  esp_bluedroid_config_t bluedroid = BT_BLUEDROID_INIT_CONFIG_DEFAULT();
  ESP_ERROR_CHECK(esp_bluedroid_init_with_cfg(&bluedroid));
  ESP_ERROR_CHECK(esp_bluedroid_enable());

  ESP_ERROR_CHECK(esp_bt_gap_register_callback(gapCallback));
  ESP_ERROR_CHECK(esp_bt_gap_set_device_name(kDeviceName));
  esp_bt_io_cap_t io = ESP_BT_IO_CAP_NONE;
  ESP_ERROR_CHECK(esp_bt_gap_set_security_param(ESP_BT_SP_IOCAP_MODE, &io, sizeof(io)));
  esp_bt_pin_code_t pin = {'0', '0', '0', '0'};
  ESP_ERROR_CHECK(esp_bt_gap_set_pin(ESP_BT_PIN_TYPE_FIXED, 4, pin));

  ESP_ERROR_CHECK(esp_hf_client_register_callback(hfpCallback));
  ESP_ERROR_CHECK(esp_hf_client_init());
  ESP_ERROR_CHECK(esp_hf_client_register_data_callback(onCallData, onMicrophoneRequest));

  ESP_ERROR_CHECK(esp_avrc_ct_init());
  ESP_ERROR_CHECK(esp_avrc_ct_register_callback(avrcControllerCallback));
  ESP_ERROR_CHECK(esp_avrc_tg_init());
  ESP_ERROR_CHECK(esp_avrc_tg_register_callback(avrcTargetCallback));
  // An empty notification capability mask leaves media volume at the source.
  esp_avrc_rn_evt_cap_mask_t events{};
  ESP_ERROR_CHECK(esp_avrc_tg_set_rn_evt_cap(&events));

  ESP_ERROR_CHECK(esp_a2d_register_callback(a2dpCallback));
  ESP_ERROR_CHECK(esp_a2d_sink_register_data_callback(onMediaData));
  ESP_ERROR_CHECK(esp_a2d_sink_init());
}
}  // namespace

extern "C" void app_main() {
  ESP_LOGI(kTag, "%s - Classic Bluetooth A2DP + HFP speakerphone", kDeviceName);
  ESP_LOGI(kTag, "I2S0 MAX98357A BCLK=%d WS=%d DOUT=%d; I2S1 INMP441 SCK=%d WS=%d SD=%d",
           kAmpBclkPin, kAmpLrclkPin, kAmpDinPin, kMicSckPin, kMicWsPin, kMicSdPin);

  esp_err_t result = nvs_flash_init();
  if (result == ESP_ERR_NVS_NO_FREE_PAGES || result == ESP_ERR_NVS_NEW_VERSION_FOUND) {
    ESP_ERROR_CHECK(nvs_flash_erase());
    result = nvs_flash_init();
  }
  ESP_ERROR_CHECK(result);

  mediaBuffer = xRingbufferCreate(kMediaBufferBytes, RINGBUF_TYPE_BYTEBUF);
  callBuffer = xRingbufferCreate(kCallBufferBytes, RINGBUF_TYPE_BYTEBUF);
  bufferLock = xSemaphoreCreateMutex();
  ESP_ERROR_CHECK(mediaBuffer && callBuffer && bufferLock ? ESP_OK : ESP_ERR_NO_MEM);
  // Create I2S0 (including its DMA interrupt) on the playback task's core.
  ESP_ERROR_CHECK(xTaskCreatePinnedToCore(playbackTask, "speaker", 5120, nullptr,
                 configMAX_PRIORITIES - 6, nullptr, 1) == pdPASS ? ESP_OK : ESP_ERR_NO_MEM);
  result = initMicrophone();
  if (result == ESP_OK) {
    ESP_ERROR_CHECK(xTaskCreatePinnedToCore(microphoneTask, "mic", 4096, nullptr, 12, nullptr, 1) == pdPASS ? ESP_OK : ESP_ERR_NO_MEM);
  } else {
    ESP_LOGW(kTag, "Microphone unavailable, SCO uplink will send silence: %s", esp_err_to_name(result));
  }
  startBluetooth();
}
