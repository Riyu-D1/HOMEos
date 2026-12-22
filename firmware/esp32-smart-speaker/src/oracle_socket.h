#pragma once

#include <WebSocketsClient.h>
#include <stdint.h>

#include "audio_manager.h"
#include "settings.h"

class Print;

class OracleSocket {
 public:
  void begin(AudioManager* audio, Settings* settings);
  void poll();
  void connect();
  void disconnect();
  void printStatus(Print& out);
  bool connected();
  void uplinkRecording();

  void setHost(const char* host);
  void setPort(uint16_t port);
  void setPath(const char* path);

 private:
  void handleEvent(WStype_t type, uint8_t* payload, size_t length);
  void handleText(const uint8_t* payload, size_t length);
  void handleBinary(const uint8_t* payload, size_t length);
  void sendText(const char* json);
  void loadCached();

  static OracleSocket* instance_;

  AudioManager* audio_ = nullptr;
  Settings* settings_ = nullptr;
  WebSocketsClient client_;
  bool started_ = false;
  char host_[81] = {};
  char path_[65] = "/";
  uint16_t port_ = 80;
  char lastClose_[72] = "never connected";
};
