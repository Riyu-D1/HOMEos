#include "settings.h"

#include <Preferences.h>
#include <cstring>

#include "config.h"

namespace {
constexpr const char* kNamespace = "speaker";
Preferences preferences;
}  // namespace

bool Settings::begin() {
  if (!preferences.begin(kNamespace, false)) {
    return false;
  }
  preferences.end();
  return true;
}

bool Settings::open(bool readOnly) const {
  return preferences.begin(kNamespace, readOnly);
}

void Settings::close() const {
  preferences.end();
}

void Settings::loadSsid(char* destination, size_t capacity) const {
  if (destination == nullptr || capacity == 0) {
    return;
  }
  destination[0] = '\0';
  if (!open(true)) {
    return;
  }
  preferences.getString("ssid", destination, capacity);
  close();
}

void Settings::loadPassword(char* destination, size_t capacity) const {
  if (destination == nullptr || capacity == 0) {
    return;
  }
  destination[0] = '\0';
  if (!open(true)) {
    return;
  }
  preferences.getString("pass", destination, capacity);
  close();
}

bool Settings::hasPassword() const {
  char value[65];
  loadPassword(value, sizeof(value));
  return value[0] != '\0';
}

void Settings::setSsid(const char* ssid) {
  if (!open(false)) {
    return;
  }
  preferences.putString("ssid", ssid != nullptr ? ssid : "");
  close();
}

void Settings::setPassword(const char* password) {
  if (!open(false)) {
    return;
  }
  preferences.putString("pass", password != nullptr ? password : "");
  close();
}

void Settings::clearWifi() {
  if (!open(false)) {
    return;
  }
  preferences.remove("ssid");
  preferences.remove("pass");
  close();
}

void Settings::loadSocketHost(char* destination, size_t capacity) const {
  if (destination == nullptr || capacity == 0) {
    return;
  }
  destination[0] = '\0';
  if (!open(true)) {
    return;
  }
  preferences.getString("ws_host", destination, capacity);
  close();
}

uint16_t Settings::socketPort() const {
  if (!open(true)) {
    return 80;
  }
  const uint16_t port = preferences.getUShort("ws_port", 80);
  close();
  return port == 0 ? 80 : port;
}

void Settings::loadSocketPath(char* destination, size_t capacity) const {
  if (destination == nullptr || capacity == 0) {
    return;
  }
  destination[0] = '\0';
  if (!open(true)) {
    return;
  }
  preferences.getString("ws_path", destination, capacity);
  close();
  if (destination[0] == '\0' && capacity > 1) {
    destination[0] = '/';
    destination[1] = '\0';
  }
}

void Settings::setSocketHost(const char* host) {
  if (!open(false)) {
    return;
  }
  preferences.putString("ws_host", host != nullptr ? host : "");
  close();
}

void Settings::setSocketPort(uint16_t port) {
  if (!open(false)) {
    return;
  }
  preferences.putUShort("ws_port", port);
  close();
}

void Settings::setSocketPath(const char* path) {
  if (!open(false)) {
    return;
  }
  preferences.putString("ws_path", path != nullptr && path[0] != '\0' ? path : "/");
  close();
}

void Settings::clearSocket() {
  if (!open(false)) {
    return;
  }
  preferences.remove("ws_host");
  preferences.remove("ws_port");
  preferences.remove("ws_path");
  close();
}

uint8_t Settings::volumePercent() const {
  if (!open(true)) {
    return kDefaultVolumePercent;
  }
  const uint8_t value = preferences.getUChar("volume", kDefaultVolumePercent);
  close();
  return value > 100 ? kDefaultVolumePercent : value;
}

void Settings::setVolumePercent(uint8_t percent) {
  if (percent > 100) {
    percent = 100;
  }
  if (!open(false)) {
    return;
  }
  preferences.putUChar("volume", percent);
  close();
}

void Settings::clearAll() {
  if (!open(false)) {
    return;
  }
  preferences.clear();
  close();
}
