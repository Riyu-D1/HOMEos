#pragma once

#include "settings.h"

class Print;

class WifiLink {
 public:
  void begin(Settings* settings);
  void service();
  void setSsid(const char* ssid);
  void setPassword(const char* password);
  void connect();
  void disconnect();
  void forget();
  void printStatus(Print& out) const;
  bool connected() const;

 private:
  Settings* settings_ = nullptr;
  bool connecting_ = false;
  uint32_t connectStartedMs_ = 0;
  char ssid_[33] = {};
};
