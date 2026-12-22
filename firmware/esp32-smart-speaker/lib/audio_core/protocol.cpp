#include "protocol.h"

#include <cstdio>
#include <cstring>
#include <cstdlib>

namespace {

const char* skipSpace(const char* cursor) {
  while (*cursor == ' ' || *cursor == '\t' || *cursor == '\n' || *cursor == '\r') {
    ++cursor;
  }
  return cursor;
}

const char* findValue(const char* json, const char* key) {
  char pattern[40];
  std::snprintf(pattern, sizeof(pattern), "\"%s\"", key);
  const char* found = std::strstr(json, pattern);
  if (found == nullptr) {
    return nullptr;
  }
  found += std::strlen(pattern);
  found = skipSpace(found);
  if (*found != ':') {
    return nullptr;
  }
  return skipSpace(found + 1);
}

bool copyJsonString(const char* cursor, char* destination, size_t capacity) {
  if (cursor == nullptr || *cursor != '"') {
    return false;
  }
  ++cursor;
  size_t used = 0;
  while (*cursor != '\0' && *cursor != '"') {
    if (used + 1 >= capacity) {
      return false;
    }
    destination[used++] = *cursor++;
  }
  if (*cursor != '"') {
    return false;
  }
  destination[used] = '\0';
  return true;
}

bool readUint(const char* cursor, uint32_t* value) {
  if (cursor == nullptr || *cursor < '0' || *cursor > '9') {
    return false;
  }
  char* end = nullptr;
  const unsigned long parsed = std::strtoul(cursor, &end, 10);
  if (end == cursor) {
    return false;
  }
  *value = static_cast<uint32_t>(parsed);
  return true;
}

ControlType typeFromName(const char* name) {
  if (std::strcmp(name, "play_start") == 0) {
    return ControlType::PlayStart;
  }
  if (std::strcmp(name, "play_end") == 0) {
    return ControlType::PlayEnd;
  }
  if (std::strcmp(name, "set_volume") == 0) {
    return ControlType::SetVolume;
  }
  if (std::strcmp(name, "capture") == 0) {
    return ControlType::Capture;
  }
  if (std::strcmp(name, "ping") == 0) {
    return ControlType::Ping;
  }
  return ControlType::Unknown;
}

size_t finish(char* destination, size_t capacity, int written) {
  if (written < 0 || static_cast<size_t>(written) >= capacity) {
    if (capacity > 0) {
      destination[0] = '\0';
    }
    return 0;
  }
  return static_cast<size_t>(written);
}

}  // namespace

bool parseControlMessage(const char* json, size_t length, ControlMessage* out) {
  if (out == nullptr) {
    return false;
  }
  *out = ControlMessage{};
  if (json == nullptr || length == 0) {
    return false;
  }

  // The extractor scans a C string. Copy so a length-bounded frame is safe.
  char local[512];
  if (length >= sizeof(local)) {
    return false;
  }
  std::memcpy(local, json, length);
  local[length] = '\0';

  if (!copyJsonString(findValue(local, "type"), out->typeName, sizeof(out->typeName))) {
    return false;
  }
  out->type = typeFromName(out->typeName);
  out->parsed = true;

  out->hasSampleRate = readUint(findValue(local, "sample_rate"), &out->sampleRate);
  out->hasFormat = copyJsonString(findValue(local, "format"), out->format, sizeof(out->format));
  out->hasChannels = readUint(findValue(local, "channels"), &out->channels);
  out->hasDuration = readUint(findValue(local, "duration_ms"), &out->durationMs);
  out->hasPercent = readUint(findValue(local, "percent"), &out->percent);

  const char* confirm = findValue(local, "confirm");
  if (confirm != nullptr && std::strncmp(confirm, "true", 4) == 0) {
    out->confirm = true;
  }
  return true;
}

size_t writeHello(char* destination, size_t capacity, const HelloFields& fields) {
  const int written = std::snprintf(
      destination, capacity,
      "{\"type\":\"hello\",\"device\":\"esp32-smart-speaker\",\"fw\":\"%s\","
      "\"mac\":\"%s\",\"chip\":\"%s\",\"sample_rate\":16000,\"format\":\"s16le\","
      "\"channels\":1,\"duplex\":\"half\",\"volume\":%u,\"amp_acked\":%s,"
      "\"mic_slot\":%d,\"mic_shift\":%u}",
      fields.version != nullptr ? fields.version : "",
      fields.macHex != nullptr ? fields.macHex : "",
      fields.chip != nullptr ? fields.chip : "",
      static_cast<unsigned>(fields.volumePercent),
      fields.ampAcknowledged ? "true" : "false",
      fields.micSlot,
      static_cast<unsigned>(fields.micShift));
  return finish(destination, capacity, written);
}

size_t writePong(char* destination, size_t capacity) {
  return finish(destination, capacity, std::snprintf(destination, capacity, "{\"type\":\"pong\"}"));
}

size_t writeAck(char* destination, size_t capacity, const char* name) {
  return finish(destination, capacity,
                std::snprintf(destination, capacity, "{\"type\":\"ack\",\"name\":\"%s\"}",
                              name != nullptr ? name : ""));
}

size_t writeError(char* destination, size_t capacity, const char* code, const char* detail) {
  return finish(destination, capacity,
                std::snprintf(destination, capacity,
                              "{\"type\":\"error\",\"code\":\"%s\",\"detail\":\"%s\"}",
                              code != nullptr ? code : "", detail != nullptr ? detail : ""));
}

size_t writeAudioStart(char* destination, size_t capacity, const char* direction, uint32_t samples) {
  return finish(destination, capacity,
                std::snprintf(destination, capacity,
                              "{\"type\":\"audio_start\",\"direction\":\"%s\","
                              "\"sample_rate\":16000,\"format\":\"s16le\",\"channels\":1,"
                              "\"samples\":%u}",
                              direction != nullptr ? direction : "", static_cast<unsigned>(samples)));
}

size_t writeAudioEnd(char* destination, size_t capacity, const char* direction, uint32_t samples) {
  return finish(destination, capacity,
                std::snprintf(destination, capacity,
                              "{\"type\":\"audio_end\",\"direction\":\"%s\",\"samples\":%u}",
                              direction != nullptr ? direction : "", static_cast<unsigned>(samples)));
}

size_t writeStatusJson(char* destination, size_t capacity, const char* state, uint8_t volumePercent,
                       bool ampAcknowledged, bool wifiUp, bool socketUp) {
  return finish(destination, capacity,
                std::snprintf(destination, capacity,
                              "{\"type\":\"status\",\"state\":\"%s\",\"volume\":%u,"
                              "\"amp_acked\":%s,\"wifi\":%s,\"socket\":%s}",
                              state != nullptr ? state : "",
                              static_cast<unsigned>(volumePercent),
                              ampAcknowledged ? "true" : "false",
                              wifiUp ? "true" : "false",
                              socketUp ? "true" : "false"));
}
