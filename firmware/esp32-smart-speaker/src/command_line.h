#pragma once

#include "audio_manager.h"
#include "oracle_socket.h"
#include "settings.h"
#include "wifi_link.h"

class CommandLine {
 public:
  CommandLine(AudioManager& audio, Settings& settings, WifiLink& wifi, OracleSocket& oracle);
  void begin();
  void service();
  void pollBackground();

 private:
  void dispatch(char* line);
  void printHelp() const;

  AudioManager& audio_;
  Settings& settings_;
  WifiLink& wifi_;
  OracleSocket& oracle_;
  char line_[160] = {};
  size_t length_ = 0;
  uint32_t defaultCaptureMs_ = kDefaultCaptureMs;
};
