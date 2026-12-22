#include "wifi_link.h"

#include <Arduino.h>
#include <WiFi.h>
#include <cstring>

void WifiLink::begin(Settings* settings) {
  settings_ = settings;
  WiFi.persistent(false);
  WiFi.mode(WIFI_STA);
  WiFi.setAutoReconnect(true);
  WiFi.disconnect(false);
  settings_->loadSsid(ssid_, sizeof(ssid_));
  if (ssid_[0] != '\0') {
    connect();
  }
}

void WifiLink::setSsid(const char* ssid) {
  if (ssid == nullptr) {
    ssid = "";
  }
  std::strncpy(ssid_, ssid, sizeof(ssid_) - 1);
  ssid_[sizeof(ssid_) - 1] = '\0';
  settings_->setSsid(ssid_);
}

void WifiLink::setPassword(const char* password) {
  settings_->setPassword(password != nullptr ? password : "");
}

void WifiLink::connect() {
  settings_->loadSsid(ssid_, sizeof(ssid_));
  if (ssid_[0] == '\0') {
    Serial.println("No SSID stored. Use WIFI_SSID first.");
    connecting_ = false;
    return;
  }
  char password[65];
  settings_->loadPassword(password, sizeof(password));
  WiFi.mode(WIFI_STA);
  WiFi.begin(ssid_, password);
  connecting_ = true;
  connectStartedMs_ = millis();
  Serial.printf("Connecting to Wi-Fi \"%s\"...\n", ssid_);
}

void WifiLink::disconnect() {
  connecting_ = false;
  WiFi.disconnect(false);
  Serial.println("Wi-Fi disconnected.");
}

void WifiLink::forget() {
  disconnect();
  ssid_[0] = '\0';
  settings_->clearWifi();
  Serial.println("Stored Wi-Fi credentials cleared.");
}

void WifiLink::service() {
  if (!connecting_) {
    return;
  }
  if (WiFi.status() == WL_CONNECTED) {
    connecting_ = false;
    Serial.printf("Wi-Fi connected. IP %s, RSSI %d dBm.\n", WiFi.localIP().toString().c_str(), WiFi.RSSI());
    return;
  }
  if (millis() - connectStartedMs_ > 20000) {
    connecting_ = false;
    WiFi.disconnect(false);
    Serial.println("Wi-Fi connection timed out.");
  }
}

bool WifiLink::connected() const {
  return WiFi.status() == WL_CONNECTED;
}

void WifiLink::printStatus(Print& out) const {
  const wl_status_t status = WiFi.status();
  const char* name = "unknown";
  switch (status) {
    case WL_IDLE_STATUS:
      name = "idle";
      break;
    case WL_CONNECTED:
      name = "connected";
      break;
    case WL_CONNECT_FAILED:
      name = "failed";
      break;
    case WL_NO_SSID_AVAIL:
      name = "ssid not found";
      break;
    case WL_DISCONNECTED:
      name = "disconnected";
      break;
    default:
      break;
  }
  out.printf("Wi-Fi %s. SSID %s. Password %s.\n", name, ssid_[0] != '\0' ? ssid_ : "(none)",
             settings_->hasPassword() ? "stored" : "empty");
  if (status == WL_CONNECTED) {
    out.printf("IP %s, RSSI %d dBm.\n", WiFi.localIP().toString().c_str(), WiFi.RSSI());
  }
}
