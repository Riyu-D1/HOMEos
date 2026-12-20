#include <algorithm>
#include <atomic>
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
#include "freertos/queue.h"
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
constexpr size_t kAudioBlockFrames = 256;
constexpr size_t kAudioQueueDepth = 12;
constexpr size_t kMicFrames = 64;
constexpr size_t kMicRingSamples = 512;
constexpr size_t kDmaCount = 4;
constexpr size_t kDmaFrames = 64;

enum class Source { Idle, Media, Call };

struct Route {
  Source source;
  uint32_t rate;
  uint32_t generation;
};

struct AudioBlock {
  uint32_t generation;
  size_t frames;
  int16_t stereo[kAudioBlockFrames * 2];
};

i2s_chan_handle_t speaker = nullptr;
i2s_chan_handle_t microphone = nullptr;
QueueHandle_t playbackQueue = nullptr;

// Bluetooth callbacks and the audio tasks run independently. Each queued
// block carries its route generation so late packets cannot cross a switch.
portMUX_TYPE audioLock = portMUX_INITIALIZER_UNLOCKED;
Route desiredRoute{Source::Idle, kDefaultMediaRate, 1};
int16_t micRing[kMicRingSamples];
size_t micRead = 0;
size_t micCount = 0;

// Profile control events are serialized by Bluedroid's callback task.
uint32_t mediaRate = kDefaultMediaRate;
bool mediaStreaming = false;
uint32_t callRate = 0;
std::atomic<size_t> mediaChannels{2};
std::atomic<unsigned> mediaVolume{32};  // 25% linear PCM amplitude.
std::atomic<unsigned> callVolume{4};    // HFP gain range is 0–15.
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
  portENTER_CRITICAL(&audioLock);
  if (desiredRoute.source != source || desiredRoute.rate != rate) {
    desiredRoute = {source, rate, desiredRoute.generation + 1};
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

void enqueuePlayback(Source source, const uint8_t* data, size_t bytes, size_t channels) {
  const Route route = getRoute();
  if (route.source != source) {
    return;
  }

  AudioBlock block{};
  block.generation = route.generation;
  const size_t frameBytes = channels * sizeof(int16_t);
  size_t frames = bytes / frameBytes;
  while (frames > 0) {
    block.frames = std::min(frames, kAudioBlockFrames);
    for (size_t i = 0; i < block.frames; ++i) {
      const int16_t left = readSample(data + i * frameBytes);
      const int16_t right = channels == 2 ? readSample(data + i * frameBytes + sizeof(int16_t)) : left;
      // The single MAX98357A speaker receives both channels, including SCO mono.
      const int16_t mono = static_cast<int16_t>((static_cast<int32_t>(left) + right) / 2);
      block.stereo[2 * i] = mono;
      block.stereo[2 * i + 1] = mono;
    }
    if (xQueueSend(playbackQueue, &block, 0) != pdPASS) {
      return;  // Bounded buffering; never block a Bluetooth callback.
    }
    frames -= block.frames;
    data += block.frames * frameBytes;
  }
}

void onMediaData(const uint8_t* data, uint32_t bytes) {
  enqueuePlayback(Source::Media, data, bytes, mediaChannels.load());
}

void onCallData(const uint8_t* data, uint32_t bytes) {
  if (getRoute().source == Source::Call) {
    enqueuePlayback(Source::Call, data, bytes, 1);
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

esp_err_t initSpeaker() {
  i2s_chan_config_t channel = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_0, I2S_ROLE_MASTER);
  channel.dma_desc_num = kDmaCount;
  channel.dma_frame_num = kDmaFrames;
  channel.auto_clear = true;
  esp_err_t result = i2s_new_channel(&channel, &speaker, nullptr);
  if (result != ESP_OK) return result;

  i2s_std_config_t config{};
  config.clk_cfg = I2S_STD_CLK_DEFAULT_CONFIG(kDefaultMediaRate);
  config.slot_cfg = I2S_STD_PHILIPS_SLOT_DEFAULT_CONFIG(I2S_DATA_BIT_WIDTH_16BIT, I2S_SLOT_MODE_STEREO);
  config.gpio_cfg.mclk = I2S_GPIO_UNUSED;
  config.gpio_cfg.bclk = static_cast<gpio_num_t>(kAmpBclkPin);
  config.gpio_cfg.ws = static_cast<gpio_num_t>(kAmpLrclkPin);
  config.gpio_cfg.dout = static_cast<gpio_num_t>(kAmpDinPin);
  config.gpio_cfg.din = I2S_GPIO_UNUSED;
  return i2s_channel_init_std_mode(speaker, &config);
}

esp_err_t initMicrophone() {
  i2s_chan_config_t channel = I2S_CHANNEL_DEFAULT_CONFIG(I2S_NUM_1, I2S_ROLE_MASTER);
  channel.dma_desc_num = kDmaCount;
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

// Only the playback task touches I2S0 at runtime.
esp_err_t switchSpeakerRate(const Route& route, bool& enabled) {
  if (enabled) {
    const esp_err_t result = i2s_channel_disable(speaker);
    if (result != ESP_OK) return result;
    enabled = false;
  }
  i2s_std_clk_config_t clock = I2S_STD_CLK_DEFAULT_CONFIG(route.rate);
  esp_err_t result = i2s_channel_reconfig_std_clock(speaker, &clock);
  if (result != ESP_OK) return result;

  // Replace any buffered audio from the previous stream with silence before
  // restarting the clocks. The TX driver also clears DMA on underrun.
  const int16_t silence[kDmaFrames * 2] = {};
  for (size_t i = 0; i < kDmaCount; ++i) {
    size_t loaded = 0;
    result = i2s_channel_preload_data(speaker, silence, sizeof(silence), &loaded);
    if (result != ESP_OK) return result;
  }
  result = i2s_channel_enable(speaker);
  enabled = result == ESP_OK;
  return result;
}

void playbackTask(void*) {
  bool enabled = false;
  uint32_t generation = 0;
  AudioBlock block{};
  for (;;) {
    const bool received = xQueueReceive(playbackQueue, &block, pdMS_TO_TICKS(10)) == pdPASS;
    const Route route = getRoute();
    if (generation != route.generation) {
      const esp_err_t result = switchSpeakerRate(route, enabled);
      if (result != ESP_OK) {
        ESP_LOGE(kTag, "I2S0 switch failed: %s", esp_err_to_name(result));
        vTaskDelay(pdMS_TO_TICKS(50));
        continue;
      }
      generation = route.generation;
      ESP_LOGI(kTag, "I2S0 %s: %lu Hz", sourceName(route.source), static_cast<unsigned long>(route.rate));
    }
    if (!received || route.source == Source::Idle || block.generation != generation) continue;

    const int gain = route.source == Source::Call ? callVolume.load() : mediaVolume.load();
    const int fullScale = route.source == Source::Call ? 15 : 127;
    for (size_t i = 0; i < block.frames * 2; ++i) {
      block.stereo[i] = static_cast<int16_t>(static_cast<int32_t>(block.stereo[i]) * gain / fullScale);
    }
    const size_t bytes = block.frames * 2 * sizeof(int16_t);
    size_t written = 0;
    const esp_err_t result = i2s_channel_write(speaker, block.stereo, bytes, &written, 40);
    if (result != ESP_OK || written != bytes) {
      ESP_LOGW(kTag, "I2S0 write: %s (%u/%u bytes)", esp_err_to_name(result),
               static_cast<unsigned>(written), static_cast<unsigned>(bytes));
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

void advertiseSpeakerphone() {
  esp_bt_cod_t cod{};
  cod.service = ESP_BT_COD_SRVC_RENDERING | ESP_BT_COD_SRVC_AUDIO | ESP_BT_COD_SRVC_TELEPHONY;
  cod.major = ESP_BT_COD_MAJOR_DEV_AV;
  cod.minor = 0x05;
  const esp_err_t result = esp_bt_gap_set_cod(cod, ESP_BT_SET_COD_ALL);
  ESP_LOGI(kTag, "Class of Device (Audio Loudspeaker / hands-free): %s (%d)", esp_err_to_name(result), result);
  ESP_ERROR_CHECK(esp_bt_gap_set_scan_mode(ESP_BT_CONNECTABLE, ESP_BT_GENERAL_DISCOVERABLE));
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
                 static_cast<unsigned long>(mediaRate), static_cast<unsigned>(mediaChannels.load()));
        updateRoute();
      }
      break;
    case ESP_A2D_AUDIO_STATE_EVT: {
      mediaStreaming = param->audio_stat.state == ESP_A2D_AUDIO_STATE_STARTED;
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
      ESP_LOGI(kTag, "HFP connection: %s", names[param->conn_stat.state]);
      if (param->conn_stat.state == ESP_HF_CLIENT_CONNECTION_STATE_DISCONNECTED) {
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

void avrcCallback(esp_avrc_tg_cb_event_t event, esp_avrc_tg_cb_param_t* param) {
  if (event == ESP_AVRC_TG_SET_ABSOLUTE_VOLUME_CMD_EVT) {
    mediaVolume = std::min<unsigned>(param->set_abs_vol.volume, 127);
    ESP_LOGI(kTag, "AVRCP media volume: %u/127", mediaVolume.load());
  } else if (event == ESP_AVRC_TG_REGISTER_NOTIFICATION_EVT && param->reg_ntf.event_id == ESP_AVRC_RN_VOLUME_CHANGE) {
    esp_avrc_rn_param_t response{};
    response.volume = mediaVolume.load();
    const esp_err_t result = esp_avrc_tg_send_rn_rsp(ESP_AVRC_RN_VOLUME_CHANGE, ESP_AVRC_RN_RSP_INTERIM, &response);
    if (result != ESP_OK) ESP_LOGW(kTag, "AVRCP volume notification: %s", esp_err_to_name(result));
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

  ESP_ERROR_CHECK(esp_avrc_tg_init());
  ESP_ERROR_CHECK(esp_avrc_tg_register_callback(avrcCallback));
  esp_avrc_rn_evt_cap_mask_t events{};
  esp_avrc_rn_evt_bit_mask_operation(ESP_AVRC_BIT_MASK_OP_SET, &events, ESP_AVRC_RN_VOLUME_CHANGE);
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

  playbackQueue = xQueueCreate(kAudioQueueDepth, sizeof(AudioBlock));
  ESP_ERROR_CHECK(playbackQueue ? ESP_OK : ESP_ERR_NO_MEM);
  ESP_ERROR_CHECK(initSpeaker());
  ESP_ERROR_CHECK(xTaskCreatePinnedToCore(playbackTask, "speaker", 4096, nullptr, 12, nullptr, 1) == pdPASS ? ESP_OK : ESP_ERR_NO_MEM);
  result = initMicrophone();
  if (result == ESP_OK) {
    ESP_ERROR_CHECK(xTaskCreatePinnedToCore(microphoneTask, "mic", 4096, nullptr, 12, nullptr, 1) == pdPASS ? ESP_OK : ESP_ERR_NO_MEM);
  } else {
    ESP_LOGW(kTag, "Microphone unavailable, SCO uplink will send silence: %s", esp_err_to_name(result));
  }
  startBluetooth();
}
