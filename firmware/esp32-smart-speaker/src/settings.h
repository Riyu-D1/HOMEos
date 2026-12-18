#pragma once

#include <stddef.h>
#include <stdint.h>

// NVS-backed bench settings. Passwords stay on the device; status output
// reports only whether one is stored.

class Settings {
 public:
  bool begin();
  void loadSsid(char* destination, size_t capacity) const;
  void loadPassword(char* destination, size_t capacity) const;
  bool hasPassword() const;
  void setSsid(const char* ssid);
  void setPassword(const char* password);
  void clearWifi();

  void loadSocketHost(char* destination, size_t capacity) const;
  uint16_t socketPort() const;
  void loadSocketPath(char* destination, size_t capacity) const;
  void setSocketHost(const char* host);
  void setSocketPort(uint16_t port);
  void setSocketPath(const char* path);
  void clearSocket();

  uint8_t volumePercent() const;
  void setVolumePercent(uint8_t percent);

  void clearAll();

 private:
  bool open(bool readOnly) const;
  void close() const;
};
