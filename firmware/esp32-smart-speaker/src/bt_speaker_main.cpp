#include <Arduino.h>
#include <BluetoothA2DPSink.h>
#include <driver/i2s.h>

#include <cstdlib>
#include <cstring>

namespace {
constexpr char kDeviceName[] = "HOMEos Mini";
constexpr uint8_t kStartupVolume = 32;  // AVRCP scale: 0–127.
BluetoothA2DPSink sink;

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

void onRemoteVolume(int volume) {
  logVolume("AVRCP", volume);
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
    Serial.println("Commands: VOL <0-100>, STATUS, REBOOT");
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
  config.dma_buf_count = 8;
  config.dma_buf_len = 64;
  config.tx_desc_auto_clear = true;
  config.mclk_multiple = I2S_MCLK_MULTIPLE_DEFAULT;
  config.bits_per_chan = I2S_BITS_PER_CHAN_DEFAULT;

  sink.set_i2s_port(I2S_NUM_0);
  sink.set_pin_config(pins);
  sink.set_i2s_config(config);
  sink.set_mono_downmix(true);  // Send both music channels to the single speaker.
  sink.set_auto_reconnect(false);
  sink.set_on_connection_state_changed(onConnectionState);
  sink.set_sample_rate_callback(onSampleRate);
  sink.set_avrc_rn_volumechange(onRemoteVolume);
  sink.set_volume(kStartupVolume);  // Apply attenuation before audio can arrive.
  logVolume("Startup", kStartupVolume);
  sink.start(kDeviceName);

  Serial.printf("Pair with \"%s\" in Bluetooth settings.\n", kDeviceName);
  Serial.println("Commands: VOL <0-100>, STATUS, REBOOT");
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
