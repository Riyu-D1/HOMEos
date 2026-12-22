#pragma once

#include <stddef.h>
#include <stdint.h>

// Text control frames for the future Oracle/Discord bridge.
// Binary WebSocket frames are little-endian signed 16-bit mono PCM at 16 kHz.
// This parser is intentionally small: it extracts the fields this firmware
// understands and ignores everything else.

enum class ControlType {
  None,
  Unknown,
  PlayStart,
  PlayEnd,
  SetVolume,
  Capture,
  Ping,
};

struct ControlMessage {
  bool parsed;
  ControlType type;
  char typeName[24];
  bool hasSampleRate;
  uint32_t sampleRate;
  bool hasFormat;
  char format[16];
  bool hasChannels;
  uint32_t channels;
  bool hasDuration;
  uint32_t durationMs;
  bool hasPercent;
  uint32_t percent;
  bool confirm;
};

struct HelloFields {
  const char* version;
  const char* macHex;
  const char* chip;
  uint8_t volumePercent;
  bool ampAcknowledged;
  int micSlot;
  uint8_t micShift;
};

bool parseControlMessage(const char* json, size_t length, ControlMessage* out);

size_t writeHello(char* destination, size_t capacity, const HelloFields& fields);
size_t writePong(char* destination, size_t capacity);
size_t writeAck(char* destination, size_t capacity, const char* name);
size_t writeError(char* destination, size_t capacity, const char* code, const char* detail);
size_t writeAudioStart(char* destination, size_t capacity, const char* direction, uint32_t samples);
size_t writeAudioEnd(char* destination, size_t capacity, const char* direction, uint32_t samples);
size_t writeStatusJson(char* destination, size_t capacity, const char* state, uint8_t volumePercent,
                       bool ampAcknowledged, bool wifiUp, bool socketUp);
