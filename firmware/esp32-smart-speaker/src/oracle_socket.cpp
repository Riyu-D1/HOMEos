#include "oracle_socket.h"

#include <Arduino.h>
#include <WiFi.h>
#include <cstdio>
#include <cstring>

#include "config.h"
#include "protocol.h"

OracleSocket* OracleSocket::instance_ = nullptr;

void OracleSocket::begin(AudioManager* audio, Settings* settings) {
  audio_ = audio;
  settings_ = settings;
  instance_ = this;
  loadCached();
  audio_->setUplink([](void* context) { static_cast<OracleSocket*>(context)->uplinkRecording(); }, this);
  client_.onEvent([](WStype_t type, uint8_t* payload, size_t length) {
    if (instance_ != nullptr) {
      instance_->handleEvent(type, payload, length);
    }
  });
  client_.setReconnectInterval(5000);
}

void OracleSocket::loadCached() {
  settings_->loadSocketHost(host_, sizeof(host_));
  settings_->loadSocketPath(path_, sizeof(path_));
  port_ = settings_->socketPort();
  if (path_[0] == '\0') {
    path_[0] = '/';
    path_[1] = '\0';
  }
}

void OracleSocket::setHost(const char* host) {
  std::snprintf(host_, sizeof(host_), "%s", host != nullptr ? host : "");
  settings_->setSocketHost(host_);
}

void OracleSocket::setPort(uint16_t port) {
  port_ = port == 0 ? 80 : port;
  settings_->setSocketPort(port_);
}

void OracleSocket::setPath(const char* path) {
  if (path == nullptr || path[0] == '\0') {
    path = "/";
  }
  std::snprintf(path_, sizeof(path_), "%s", path);
  settings_->setSocketPath(path_);
}

void OracleSocket::connect() {
  loadCached();
  if (WiFi.status() != WL_CONNECTED) {
    Serial.println("WebSocket needs Wi-Fi. Use WIFI_CONNECT first.");
    return;
  }
  if (host_[0] == '\0') {
    Serial.println("No WebSocket host stored. Use WS_HOST first.");
    return;
  }
  if (started_) {
    client_.disconnect();
  }
  client_.begin(host_, port_, path_);
  started_ = true;
  Serial.printf("WebSocket connecting to ws://%s:%u%s\n", host_, static_cast<unsigned>(port_), path_);
  Serial.println("This build speaks plain ws. Terminate TLS at the server or a proxy.");
}

void OracleSocket::disconnect() {
  if (started_) {
    client_.disconnect();
  }
  started_ = false;
  std::snprintf(lastClose_, sizeof(lastClose_), "disconnected by command");
  Serial.println("WebSocket disconnected.");
}

void OracleSocket::poll() {
  if (started_) {
    client_.loop();
  }
}

bool OracleSocket::connected() {
  return started_ && client_.isConnected();
}

void OracleSocket::sendText(const char* json) {
  if (!connected() || json == nullptr) {
    return;
  }
  client_.sendTXT(json);
}

void OracleSocket::handleEvent(WStype_t type, uint8_t* payload, size_t length) {
  switch (type) {
    case WStype_CONNECTED:
      std::snprintf(lastClose_, sizeof(lastClose_), "connected");
      Serial.printf("WebSocket connected to %s\n", payload != nullptr ? reinterpret_cast<char*>(payload) : host_);
      {
        uint8_t mac[6] = {};
        WiFi.macAddress(mac);
        char macHex[18];
        std::snprintf(macHex, sizeof(macHex), "%02X:%02X:%02X:%02X:%02X:%02X", mac[0], mac[1], mac[2], mac[3],
                      mac[4], mac[5]);
        char json[384];
        HelloFields fields{kFirmwareVersion, macHex, ESP.getChipModel(), audio_->volumePercent(),
                           audio_->ampAcknowledged(), audio_->micSlot(), audio_->micShift()};
        if (writeHello(json, sizeof(json), fields) > 0) {
          sendText(json);
        }
      }
      break;
    case WStype_DISCONNECTED:
      std::snprintf(lastClose_, sizeof(lastClose_), "disconnected");
      Serial.println("WebSocket disconnected.");
      break;
    case WStype_TEXT:
      handleText(payload, length);
      break;
    case WStype_BIN:
      handleBinary(payload, length);
      break;
    case WStype_ERROR:
      std::snprintf(lastClose_, sizeof(lastClose_), "error");
      Serial.println("WebSocket error.");
      break;
    default:
      break;
  }
}

void OracleSocket::handleText(const uint8_t* payload, size_t length) {
  ControlMessage message;
  if (!parseControlMessage(reinterpret_cast<const char*>(payload), length, &message)) {
    char json[160];
    writeError(json, sizeof(json), "bad_json", "missing type");
    sendText(json);
    return;
  }

  char json[200];
  if (message.type == ControlType::Ping) {
    writePong(json, sizeof(json));
    sendText(json);
    return;
  }
  if (message.type == ControlType::PlayEnd) {
    audio_->endDownlink();
    writeAck(json, sizeof(json), "play_end");
    sendText(json);
    return;
  }
  if (message.type == ControlType::PlayStart) {
    if (!message.hasSampleRate || message.sampleRate != kSampleRateHz || !message.hasFormat ||
        std::strcmp(message.format, "s16le") != 0 || !message.hasChannels || message.channels != 1) {
      writeError(json, sizeof(json), "unsupported_format", "need 16000 Hz s16le mono");
      sendText(json);
      return;
    }
    const char* reason = nullptr;
    if (!audio_->beginDownlink(&reason)) {
      writeError(json, sizeof(json), reason != nullptr ? reason : "rejected", "downlink not started");
      sendText(json);
      return;
    }
    writeAck(json, sizeof(json), "play_start");
    sendText(json);
    return;
  }
  if (message.type == ControlType::SetVolume) {
    if (!message.hasPercent || message.percent > 100) {
      writeError(json, sizeof(json), "bad_volume", "percent 0 to 100");
      sendText(json);
      return;
    }
    const char* reason = nullptr;
    if (!audio_->setVolume(static_cast<uint8_t>(message.percent), message.confirm, &reason)) {
      writeError(json, sizeof(json), "volume_locked", reason != nullptr ? reason : "rejected");
      sendText(json);
      return;
    }
    settings_->setVolumePercent(audio_->volumePercent());
    writeAck(json, sizeof(json), "set_volume");
    sendText(json);
    return;
  }
  if (message.type == ControlType::Capture) {
    if (!message.hasDuration) {
      writeError(json, sizeof(json), "bad_capture", "duration_ms required");
      sendText(json);
      return;
    }
    if (audio_->busy() || audio_->capturing() || audio_->downlinkArmed()) {
      writeError(json, sizeof(json), "busy", "half duplex");
      sendText(json);
      return;
    }
    audio_->requestCapture(message.durationMs, true);
    writeAck(json, sizeof(json), "capture");
    sendText(json);
    return;
  }
  writeError(json, sizeof(json), "unknown_type", message.typeName);
  sendText(json);
}

void OracleSocket::handleBinary(const uint8_t* payload, size_t length) {
  if (payload == nullptr || length < 2) {
    return;
  }
  int16_t chunk[128];
  size_t offset = 0;
  const size_t samples = length / 2;
  bool ok = true;
  while (offset < samples) {
    size_t count = samples - offset;
    if (count > 128) {
      count = 128;
    }
    for (size_t i = 0; i < count; ++i) {
      const size_t byteIndex = (offset + i) * 2;
      const uint16_t lo = payload[byteIndex];
      const uint16_t hi = payload[byteIndex + 1];
      chunk[i] = static_cast<int16_t>(lo | (hi << 8));
    }
    if (!audio_->pushDownlink(chunk, count)) {
      ok = false;
      break;
    }
    offset += count;
  }
  if (!ok) {
    char json[160];
    writeError(json, sizeof(json), "downlink_dropped", "playback ring full or speaker locked");
    sendText(json);
  }
}

void OracleSocket::uplinkRecording() {
  if (!connected()) {
    Serial.println("Uplink skipped: WebSocket is not connected.");
    return;
  }
  const int16_t* samples = audio_->recording();
  const size_t count = audio_->recordingSamples();
  char json[200];
  writeAudioStart(json, sizeof(json), "uplink", static_cast<uint32_t>(count));
  sendText(json);
  uint8_t bytes[512];
  size_t offset = 0;
  while (offset < count) {
    size_t chunk = count - offset;
    if (chunk > 256) {
      chunk = 256;
    }
    for (size_t i = 0; i < chunk; ++i) {
      const uint16_t word = static_cast<uint16_t>(samples[offset + i]);
      bytes[i * 2] = static_cast<uint8_t>(word & 0xFF);
      bytes[i * 2 + 1] = static_cast<uint8_t>((word >> 8) & 0xFF);
    }
    client_.sendBIN(bytes, chunk * 2);
    offset += chunk;
  }
  writeAudioEnd(json, sizeof(json), "uplink", static_cast<uint32_t>(count));
  sendText(json);
  Serial.printf("Uplink sent %u samples.\n", static_cast<unsigned>(count));
}

void OracleSocket::printStatus(Print& out) {
  out.printf("WebSocket %s ws://%s:%u%s\n", connected() ? "connected" : "down",
             host_[0] != '\0' ? host_ : "(no host)", static_cast<unsigned>(port_), path_);
  out.printf("Last socket state: %s\n", lastClose_);
  out.println("Plain ws only. Discord stays on the Oracle host, not on this device.");
}
