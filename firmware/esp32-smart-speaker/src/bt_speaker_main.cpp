#include <Arduino.h>
#include <BluetoothA2DPSink.h>
#include <driver/i2s.h>
#include <esp_gap_bt_api.h>

#include <atomic>
#include <cmath>
#include <cstdlib>
#include <cstring>

namespace {
constexpr char kDeviceName[] = "HOMEos Mini";
// The library's exponential curve gives roughly 35% PCM amplitude at 95/127.
constexpr uint8_t kStartupVolume = 95;
constexpr size_t kDmaBufferCount = 8;
constexpr size_t kDmaBufferFrames = 64;
constexpr char kCommands[] = "Commands: VOL <0-100>, STATUS, TONE, REBOOT";

class SpeakerSink : public BluetoothA2DPSink {
 public:
  bool requestTone() {
    if (tonePending_.exchange(true)) {
      return false;
    }
    // Run on the sink's event task, alongside its I2S clock and state changes.
    if (!app_work_dispatch(runTone, 0, nullptr, 0)) {
      tonePending_ = false;
      return false;
    }
    return true;
  }

 private:
  void av_hdl_a2d_evt(uint16_t event, void* param) override {
    BluetoothA2DPSink::av_hdl_a2d_evt(event, param);
    if (event != ESP_A2D_PROF_STATE_EVT ||
        static_cast<const esp_a2d_cb_param_t*>(param)->a2d_prof_stat.init_state != ESP_A2D_INIT_SUCCESS) {
      return;
    }

    // The sink initializes its profiles asynchronously after start(). Set the
    // class after initialization so the Bluetooth stack cannot overwrite it.
    esp_bt_cod_t cod = {};
    cod.service = ESP_BT_COD_SRVC_RENDERING | ESP_BT_COD_SRVC_AUDIO;
    cod.major = ESP_BT_COD_MAJOR_DEV_AV;
    cod.minor = 0x05;  // Loudspeaker.
    const esp_err_t result = esp_bt_gap_set_cod(cod, ESP_BT_SET_COD_ALL);
    Serial.printf("BT Class of Device (Audio Loudspeaker): %s (%d)\n",
                  esp_err_to_name(result), static_cast<int>(result));
  }

  static void runTone(uint16_t, void*);
  std::atomic<bool> tonePending_{false};
};

SpeakerSink sink;

unsigned volumePercent(int volume) {
  return (volume * 100 + 63) / 127;
}

void logVolume(const char* source, int volume) {
  Serial.printf("%s volume: %u%% (%d/127)\n", source, volumePercent(volume), volume);
}

void logHeap() {
  Serial.printf("Free heap: %u bytes\n", static_cast<unsigned>(ESP.getFreeHeap()));
}

void onConnectionState(esp_a2d_connection_state_t state, void*) {
  switch (state) {
    case ESP_A2D_CONNECTION_STATE_CONNECTING:
      Serial.println("BT connecting");
      break;
    case ESP_A2D_CONNECTION_STATE_CONNECTED:
      Serial.println("BT connected");
      logHeap();
      break;
    case ESP_A2D_CONNECTION_STATE_DISCONNECTING:
      Serial.println("BT disconnecting");
      break;
    case ESP_A2D_CONNECTION_STATE_DISCONNECTED:
      Serial.println("BT disconnected; ready to pair or reconnect");
      logHeap();
      break;
  }
}

void onSampleRate(uint16_t rate) {
  Serial.printf("BT sample rate: %u Hz\n", static_cast<unsigned>(rate));
}

void onAudioState(esp_a2d_audio_state_t state, void*) {
  switch (state) {
    case ESP_A2D_AUDIO_STATE_STARTED:
      Serial.println("A2DP audio started");
      break;
    case ESP_A2D_AUDIO_STATE_REMOTE_SUSPEND:
      Serial.println("A2DP audio suspended");
      break;
    case ESP_A2D_AUDIO_STATE_STOPPED:
      Serial.println("A2DP audio stopped");
      break;
  }
}

void onRemoteVolume(int volume) {
  logVolume("AVRCP", volume);
}

void playTone() {
  if (sink.get_connection_state() != ESP_A2D_CONNECTION_STATE_DISCONNECTED) {
    Serial.println("TONE is available when Bluetooth is disconnected");
    return;
  }

  // Reuse the installed I2S driver and its current clock (even after a stream).
  const esp_err_t started = i2s_start(I2S_NUM_0);
  if (started != ESP_OK) {
    Serial.printf("TONE: I2S start failed (%s)\n", esp_err_to_name(started));
    return;
  }
  const float rate = i2s_get_clk(I2S_NUM_0);
  if (!(rate >= 8000 && rate <= 50000)) {
    Serial.println("TONE: invalid I2S sample rate");
    return;
  }
  const esp_err_t cleared = i2s_zero_dma_buffer(I2S_NUM_0);
  if (cleared != ESP_OK) {
    Serial.printf("TONE: I2S clear failed (%s)\n", esp_err_to_name(cleared));
    return;
  }

  constexpr float kToneHz = 440.0f;
  constexpr float kAmplitude = 4096.0f;  // 12.5% of full-scale PCM.
  constexpr float kTwoPi = 6.28318530718f;
  const size_t toneFrames = static_cast<size_t>(rate * 0.18f);
  const size_t fadeFrames = static_cast<size_t>(rate * 0.005f);
  const size_t totalFrames = toneFrames + kDmaBufferCount * kDmaBufferFrames;
  int16_t samples[kDmaBufferFrames * 2];

  Serial.println("TONE: 440 Hz");
  for (size_t offset = 0; offset < totalFrames;) {
    const size_t count = min(kDmaBufferFrames, totalFrames - offset);
    for (size_t i = 0; i < count; ++i) {
      const size_t frame = offset + i;
      int16_t sample = 0;
      if (frame < toneFrames) {
        const size_t edge = min(frame, toneFrames - 1 - frame);
        const float envelope = min(1.0f, static_cast<float>(edge) / fadeFrames);
        sample = static_cast<int16_t>(kAmplitude * envelope * sinf(kTwoPi * kToneHz * frame / rate));
      }
      samples[2 * i] = sample;
      samples[2 * i + 1] = sample;
    }
    const size_t bytes = count * 2 * sizeof(int16_t);
    size_t written = 0;
    const esp_err_t result = i2s_write(I2S_NUM_0, samples, bytes, &written, pdMS_TO_TICKS(50));
    if (result != ESP_OK || written != bytes) {
      Serial.printf("TONE: I2S write failed (%s, %u/%u bytes)\n", esp_err_to_name(result),
                    static_cast<unsigned>(written), static_cast<unsigned>(bytes));
      i2s_zero_dma_buffer(I2S_NUM_0);
      return;
    }
    offset += count;
  }
  // Trailing silence drains the DMA ring and prevents a click after the beep.
  Serial.println("TONE complete");
}

void SpeakerSink::runTone(uint16_t, void*) {
  playTone();
  sink.tonePending_ = false;
}

void printStatus() {
  Serial.printf("BT %s (%s)\n", sink.is_connected() ? "connected" : "disconnected", kDeviceName);
  Serial.printf("AVRCP %s\n", sink.is_avrc_connected() ? "connected" : "disconnected");
  logVolume("Current", sink.get_volume());
  if (sink.is_connected() && sink.sample_rate() != 0) {
    Serial.printf("BT sample rate: %u Hz\n", static_cast<unsigned>(sink.sample_rate()));
  }
  logHeap();
}

void handleCommand(const char* line) {
  if (strcmp(line, "STATUS") == 0) {
    printStatus();
  } else if (strcmp(line, "TONE") == 0) {
    if (!sink.requestTone()) {
      Serial.println("TONE: speaker busy, try again");
    }
  } else if (strcmp(line, "REBOOT") == 0) {
    Serial.println("Rebooting...");
    Serial.flush();
    ESP.restart();
  } else if (strncmp(line, "VOL", 3) == 0) {
    char* end = nullptr;
    const long percent = strtol(line + 3, &end, 10);
    if (line[3] != ' ' || end == line + 3 || *end != '\0' || percent < 0 || percent > 100) {
      Serial.println("Usage: VOL <0-100>");
      return;
    }
    sink.set_volume(static_cast<uint8_t>((percent * 127 + 50) / 100));
    logVolume("Serial", sink.get_volume());
  } else {
    Serial.println(kCommands);
  }
}
}  // namespace

void setup() {
  Serial.begin(115200);
  delay(250);
  Serial.println("\nHOMEos Mini - Bluetooth A2DP speaker");
  Serial.printf("Chip: %s, flash: %u bytes, PSRAM: %u bytes\n", ESP.getChipModel(),
                static_cast<unsigned>(ESP.getFlashChipSize()), static_cast<unsigned>(ESP.getPsramSize()));
  Serial.println("I2S0: BCLK=26, WS=25, DOUT=22 (MAX98357A)");
  logHeap();

  i2s_pin_config_t pins = {};
  pins.mck_io_num = I2S_PIN_NO_CHANGE;
  pins.bck_io_num = 26;
  pins.ws_io_num = 25;
  pins.data_out_num = 22;
  pins.data_in_num = I2S_PIN_NO_CHANGE;

  i2s_config_t config = {};
  config.mode = static_cast<i2s_mode_t>(I2S_MODE_MASTER | I2S_MODE_TX);
  config.sample_rate = 44100;  // The sink updates the clock to match the source.
  config.bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT;
  config.channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT;
  config.communication_format = I2S_COMM_FORMAT_STAND_I2S;
  config.dma_buf_count = kDmaBufferCount;
  config.dma_buf_len = kDmaBufferFrames;
  config.tx_desc_auto_clear = true;
  config.mclk_multiple = I2S_MCLK_MULTIPLE_DEFAULT;
  config.bits_per_chan = I2S_BITS_PER_CHAN_DEFAULT;

  sink.set_i2s_port(I2S_NUM_0);
  sink.set_pin_config(pins);
  sink.set_i2s_config(config);
  sink.set_mono_downmix(true);  // Send both music channels to the single speaker.
  sink.set_auto_reconnect(true);
  sink.set_on_connection_state_changed(onConnectionState);
  sink.set_on_audio_state_changed(onAudioState);
  sink.set_sample_rate_callback(onSampleRate);
  sink.set_avrc_rn_volumechange(onRemoteVolume);
  sink.set_volume(kStartupVolume);  // Apply attenuation before audio can arrive.
  logVolume("Startup", kStartupVolume);
  sink.start(kDeviceName);

  Serial.printf("Pair with \"%s\" in Bluetooth settings.\n", kDeviceName);
  Serial.println(kCommands);
  logHeap();
}

void loop() {
  static char line[48];
  static size_t length = 0;
  static bool discard = false;

  while (Serial.available() > 0) {
    const char ch = static_cast<char>(Serial.read());
    if (ch == '\n' || ch == '\r') {
      if (discard) {
        Serial.println("Command too long");
      } else if (length > 0) {
        line[length] = '\0';
        handleCommand(line);
      }
      length = 0;
      discard = false;
    } else if (!discard) {
      if (length < sizeof(line) - 1 && ch != '\0') {
        line[length++] = ch;
      } else {
        discard = true;
      }
    }
  }
  delay(10);
}
