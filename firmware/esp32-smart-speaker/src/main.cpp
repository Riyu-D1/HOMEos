#include <Arduino.h>
#include <cstring>

#include "audio_manager.h"
#include "command_line.h"
#include "config.h"
#include "oracle_socket.h"
#include "settings.h"
#include "wifi_link.h"

namespace {
Settings settings;
AudioManager audio;
WifiLink wifi;
OracleSocket oracle;
CommandLine commandLine(audio, settings, wifi, oracle);
}  // namespace

void setup() {
  Serial.begin(115200);
  delay(250);
  Serial.println();
  Serial.printf("esp32-smart-speaker %s\n", kFirmwareVersion);
  Serial.printf("Chip %s, flash %u bytes\n", ESP.getChipModel(), static_cast<unsigned>(ESP.getFlashChipSize()));
  if (strcmp(ESP.getChipModel(), "ESP32") != 0) {
    Serial.println("Stop. GPIO 22 and GPIO 25 are classic ESP32 pins. This image is built for esp32dev.");
  }

  const bool settingsOk = settings.begin();
  audio.begin(settingsOk ? settings.volumePercent() : kDefaultVolumePercent);
  wifi.begin(&settings);
  oracle.begin(&audio, &settings);
  commandLine.begin();

  Serial.println();
  Serial.println("Amplifier lines are held low. Speaker clocks will not start until AMP_ACK.");
  Serial.println("Before AMP_ACK:");
  Serial.println("  1. Measure MAX98357A VIN between 2.5 V and 5.5 V. Do not use the ESP32 3.3 V pin.");
  Serial.println("  2. Do not power VIN from the board 5 V pin until that pin is identified.");
  Serial.println("  3. Common GND with the ESP32. Never tie SPK+ or SPK- to GND.");
  Serial.println("  4. Measure the speaker, disconnected from the amplifier, before the first tone.");
  Serial.println("  5. Confirm the module's SD_MODE pin is out of shutdown.");
  Serial.println("AMP_ACK is not stored. It does not prove the supply is safe.");
}

void loop() {
  commandLine.service();
  wifi.service();
  oracle.poll();
  audio.service();
}
