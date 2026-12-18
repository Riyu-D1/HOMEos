#include "command_line.h"

#include <Arduino.h>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace {

void trim(char* text) {
  if (text == nullptr) {
    return;
  }
  char* start = text;
  while (*start == ' ' || *start == '\t') {
    ++start;
  }
  if (start != text) {
    std::memmove(text, start, std::strlen(start) + 1);
  }
  size_t length = std::strlen(text);
  while (length > 0 && (text[length - 1] == ' ' || text[length - 1] == '\t')) {
    text[--length] = '\0';
  }
}

void upperToken(char* token) {
  for (char* cursor = token; *cursor != '\0' && *cursor != ' '; ++cursor) {
    *cursor = static_cast<char>(std::toupper(static_cast<unsigned char>(*cursor)));
  }
}

bool equalsCommand(const char* line, const char* command) {
  const size_t length = std::strlen(command);
  if (std::strncmp(line, command, length) != 0) {
    return false;
  }
  return line[length] == '\0' || line[length] == ' ';
}

const char* argument(const char* line, const char* command) {
  const size_t length = std::strlen(command);
  const char* cursor = line + length;
  while (*cursor == ' ') {
    ++cursor;
  }
  return cursor;
}

bool parseUint(const char* text, uint32_t* value) {
  if (text == nullptr || *text < '0' || *text > '9') {
    return false;
  }
  char* end = nullptr;
  const unsigned long parsed = std::strtoul(text, &end, 10);
  if (end == text || (*end != '\0' && *end != ' ')) {
    return false;
  }
  *value = static_cast<uint32_t>(parsed);
  return true;
}

}  // namespace

CommandLine::CommandLine(AudioManager& audio, Settings& settings, WifiLink& wifi, OracleSocket& oracle)
    : audio_(audio), settings_(settings), wifi_(wifi), oracle_(oracle) {}

void CommandLine::begin() {
  audio_.setPoll([](void* context) { static_cast<CommandLine*>(context)->pollBackground(); }, this);
  printHelp();
}

void CommandLine::pollBackground() {
  wifi_.service();
  oracle_.poll();
  while (Serial.available() > 0) {
    const char next = static_cast<char>(Serial.read());
    if (next == '\r') {
      continue;
    }
    if (next == '\n') {
      line_[length_] = '\0';
      trim(line_);
      upperToken(line_);
      if (equalsCommand(line_, "STOP")) {
        audio_.requestStop();
        Serial.println("STOP");
      }
      length_ = 0;
      line_[0] = '\0';
      continue;
    }
    if (next == '\b' || next == 127) {
      if (length_ > 0) {
        --length_;
      }
      continue;
    }
    if (length_ + 1 < sizeof(line_)) {
      line_[length_++] = next;
    }
  }
}

void CommandLine::service() {
  while (Serial.available() > 0) {
    const char next = static_cast<char>(Serial.read());
    if (next == '\r') {
      continue;
    }
    if (next == '\n') {
      line_[length_] = '\0';
      Serial.println();
      trim(line_);
      if (line_[0] != '\0') {
        dispatch(line_);
      }
      length_ = 0;
      line_[0] = '\0';
      continue;
    }
    if (next == '\b' || next == 127) {
      if (length_ > 0) {
        --length_;
        Serial.print("\b \b");
      }
      continue;
    }
    if (length_ + 1 >= sizeof(line_)) {
      continue;
    }
    line_[length_++] = next;
    Serial.write(next);
  }
}

void CommandLine::printHelp() const {
  Serial.println();
  Serial.println("Commands:");
  Serial.println("  HELP");
  Serial.println("  STATUS");
  Serial.println("  MIC_TEST [ms]          default 2000, max 10000");
  Serial.println("  MIC_SLOT <0|1>         INMP441 with L/R grounded should be slot 0");
  Serial.println("  MIC_SHIFT <0-24>       default 16, top 16 of a 24-bit slot");
  Serial.println("  AMP_ACK                unlocks speaker clocks; does not test the supply");
  Serial.println("  SPEAKER_TEST [hz] [ms] default 440 Hz, 1000 ms");
  Serial.println("  RECORD [ms]            100 to 5000, then PLAYBACK");
  Serial.println("  PLAYBACK");
  Serial.println("  BUFFER <ms>            default duration for MIC_TEST and RECORD");
  Serial.println("  VOLUME <0-100> [CONFIRM]   above 25 needs CONFIRM");
  Serial.println("  STOP");
  Serial.println("  DUPLEX_PROBE           tries both I2S ports; not the normal path");
  Serial.println("  WIFI_SSID <name>");
  Serial.println("  WIFI_PASS <secret>     empty stores an open network");
  Serial.println("  WIFI_CONNECT");
  Serial.println("  WIFI_DISCONNECT");
  Serial.println("  WIFI_FORGET");
  Serial.println("  WIFI_STATUS");
  Serial.println("  WS_HOST <host>");
  Serial.println("  WS_PORT <port>");
  Serial.println("  WS_PATH </path>");
  Serial.println("  WS_CONNECT             plain ws only");
  Serial.println("  WS_DISCONNECT");
  Serial.println("  WS_STATUS");
  Serial.println("  UPLINK                 send the last recording");
  Serial.println("  NVS_CLEAR CONFIRM");
  Serial.println("Speaker clocks stay off until AMP_ACK. SPK+ and SPK- must not go to ground.");
}

void CommandLine::dispatch(char* line) {
  upperToken(line);
  if (equalsCommand(line, "HELP")) {
    printHelp();
    return;
  }
  if (equalsCommand(line, "STATUS")) {
    audio_.printStatus(Serial);
    wifi_.printStatus(Serial);
    oracle_.printStatus(Serial);
    Serial.printf("Default capture %u ms.\n", static_cast<unsigned>(defaultCaptureMs_));
    return;
  }
  if (equalsCommand(line, "MIC_TEST")) {
    uint32_t ms = defaultCaptureMs_;
    const char* arg = argument(line, "MIC_TEST");
    if (*arg != '\0' && !parseUint(arg, &ms)) {
      Serial.println("Usage: MIC_TEST [ms]");
      return;
    }
    audio_.micTest(ms, Serial);
    return;
  }
  if (equalsCommand(line, "MIC_SLOT")) {
    uint32_t slot = 0;
    if (!parseUint(argument(line, "MIC_SLOT"), &slot) || slot > 1) {
      Serial.println("Usage: MIC_SLOT 0 or MIC_SLOT 1");
      return;
    }
    audio_.setMicSlot(static_cast<int>(slot));
    Serial.printf("Microphone slot %u selected.\n", static_cast<unsigned>(slot));
    return;
  }
  if (equalsCommand(line, "MIC_SHIFT")) {
    uint32_t shift = 0;
    if (!parseUint(argument(line, "MIC_SHIFT"), &shift) || shift > 24) {
      Serial.println("Usage: MIC_SHIFT 0 to 24");
      return;
    }
    audio_.setMicShift(static_cast<uint8_t>(shift));
    Serial.printf("Microphone shift %u.\n", static_cast<unsigned>(shift));
    return;
  }
  if (equalsCommand(line, "AMP_ACK")) {
    audio_.acknowledgeAmplifier();
    Serial.println("Amplifier unlock recorded for this boot only.");
    Serial.println("If VIN is still unpowered, do not run SPEAKER_TEST. I2S highs can back-power the chip.");
    return;
  }
  if (equalsCommand(line, "SPEAKER_TEST")) {
    uint32_t hz = kDefaultToneHz;
    uint32_t ms = kDefaultToneMs;
    const char* arg = argument(line, "SPEAKER_TEST");
    if (*arg != '\0') {
      if (!parseUint(arg, &hz)) {
        Serial.println("Usage: SPEAKER_TEST [hz] [ms]");
        return;
      }
      while (*arg != '\0' && *arg != ' ') {
        ++arg;
      }
      while (*arg == ' ') {
        ++arg;
      }
      if (*arg != '\0' && !parseUint(arg, &ms)) {
        Serial.println("Usage: SPEAKER_TEST [hz] [ms]");
        return;
      }
    }
    audio_.speakerTest(hz, ms, Serial);
    return;
  }
  if (equalsCommand(line, "RECORD")) {
    uint32_t ms = defaultCaptureMs_;
    const char* arg = argument(line, "RECORD");
    if (*arg != '\0' && !parseUint(arg, &ms)) {
      Serial.println("Usage: RECORD [ms]");
      return;
    }
    audio_.record(ms, Serial);
    return;
  }
  if (equalsCommand(line, "PLAYBACK")) {
    audio_.playback(Serial);
    return;
  }
  if (equalsCommand(line, "BUFFER")) {
    uint32_t ms = 0;
    if (!parseUint(argument(line, "BUFFER"), &ms) || ms < kMinCaptureMs || ms > kMaxCaptureMs) {
      Serial.printf("Usage: BUFFER %u to %u\n", static_cast<unsigned>(kMinCaptureMs),
                    static_cast<unsigned>(kMaxCaptureMs));
      return;
    }
    defaultCaptureMs_ = ms;
    Serial.printf("Default capture is %u ms.\n", static_cast<unsigned>(ms));
    return;
  }
  if (equalsCommand(line, "VOLUME")) {
    uint32_t percent = 0;
    const char* arg = argument(line, "VOLUME");
    if (!parseUint(arg, &percent) || percent > 100) {
      Serial.println("Usage: VOLUME 0 to 100 [CONFIRM]");
      return;
    }
    while (*arg != '\0' && *arg != ' ') {
      ++arg;
    }
    while (*arg == ' ') {
      ++arg;
    }
    char extra[16];
    std::snprintf(extra, sizeof(extra), "%s", arg);
    upperToken(extra);
    const bool confirm = std::strcmp(extra, "CONFIRM") == 0;
    const char* reason = nullptr;
    if (!audio_.setVolume(static_cast<uint8_t>(percent), confirm, &reason)) {
      Serial.println(reason != nullptr ? reason : "Volume rejected.");
      return;
    }
    settings_.setVolumePercent(audio_.volumePercent());
    Serial.printf("Volume %u%%.\n", static_cast<unsigned>(audio_.volumePercent()));
    return;
  }
  if (equalsCommand(line, "STOP")) {
    audio_.stop(Serial);
    return;
  }
  if (equalsCommand(line, "DUPLEX_PROBE")) {
    audio_.duplexProbe(Serial);
    return;
  }
  if (equalsCommand(line, "WIFI_SSID")) {
    char* value = line + std::strlen("WIFI_SSID");
    while (*value == ' ') {
      ++value;
    }
    if (*value == '\0') {
      Serial.println("Usage: WIFI_SSID your network");
      return;
    }
    wifi_.setSsid(value);
    Serial.printf("SSID stored (%u characters).\n", static_cast<unsigned>(std::strlen(value)));
    return;
  }
  if (equalsCommand(line, "WIFI_PASS")) {
    char* value = line + std::strlen("WIFI_PASS");
    while (*value == ' ') {
      ++value;
    }
    wifi_.setPassword(value);
    Serial.println(*value == '\0' ? "Password cleared." : "Password stored. It is not printed back.");
    return;
  }
  if (equalsCommand(line, "WIFI_CONNECT")) {
    wifi_.connect();
    return;
  }
  if (equalsCommand(line, "WIFI_DISCONNECT")) {
    wifi_.disconnect();
    return;
  }
  if (equalsCommand(line, "WIFI_FORGET")) {
    wifi_.forget();
    return;
  }
  if (equalsCommand(line, "WIFI_STATUS")) {
    wifi_.printStatus(Serial);
    return;
  }
  if (equalsCommand(line, "WS_HOST")) {
    const char* value = argument(line, "WS_HOST");
    if (*value == '\0' || std::strlen(value) > 80) {
      Serial.println("Usage: WS_HOST hostname-or-ip");
      return;
    }
    oracle_.setHost(value);
    Serial.printf("WebSocket host stored.\n");
    return;
  }
  if (equalsCommand(line, "WS_PORT")) {
    uint32_t port = 0;
    if (!parseUint(argument(line, "WS_PORT"), &port) || port == 0 || port > 65535) {
      Serial.println("Usage: WS_PORT 1 to 65535");
      return;
    }
    oracle_.setPort(static_cast<uint16_t>(port));
    Serial.printf("WebSocket port %u.\n", static_cast<unsigned>(port));
    return;
  }
  if (equalsCommand(line, "WS_PATH")) {
    const char* value = argument(line, "WS_PATH");
    if (value[0] != '/' || std::strlen(value) > 64) {
      Serial.println("Usage: WS_PATH /socket");
      return;
    }
    oracle_.setPath(value);
    Serial.println("WebSocket path stored.");
    return;
  }
  if (equalsCommand(line, "WS_CONNECT")) {
    oracle_.connect();
    return;
  }
  if (equalsCommand(line, "WS_DISCONNECT")) {
    oracle_.disconnect();
    return;
  }
  if (equalsCommand(line, "WS_STATUS")) {
    oracle_.printStatus(Serial);
    return;
  }
  if (equalsCommand(line, "UPLINK")) {
    oracle_.uplinkRecording();
    return;
  }
  if (equalsCommand(line, "NVS_CLEAR")) {
    char extra[16];
    std::snprintf(extra, sizeof(extra), "%s", argument(line, "NVS_CLEAR"));
    upperToken(extra);
    if (std::strcmp(extra, "CONFIRM") != 0) {
      Serial.println("Usage: NVS_CLEAR CONFIRM");
      return;
    }
    settings_.clearAll();
    wifi_.forget();
    Serial.println("NVS cleared. Volume returns to 8% on the next boot.");
    return;
  }
  Serial.println("Unknown command. Type HELP.");
}
