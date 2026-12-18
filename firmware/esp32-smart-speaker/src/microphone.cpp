#include "microphone.h"

#include <Arduino.h>
#include <cstdio>
#include <cstring>

#include "driver/gpio.h"
#include "driver/i2s.h"
#include "esp_err.h"

#include "config.h"

namespace {

void driveLow(int pin) {
  gpio_reset_pin(static_cast<gpio_num_t>(pin));
  gpio_set_direction(static_cast<gpio_num_t>(pin), GPIO_MODE_OUTPUT);
  gpio_set_level(static_cast<gpio_num_t>(pin), 0);
}

}  // namespace

void Microphone::setError(const char* message) {
  std::snprintf(error_, sizeof(error_), "%s", message != nullptr ? message : "");
}

bool Microphone::install() {
  if (installed_) {
    return true;
  }
  error_[0] = '\0';
  pendingClear();

  i2s_config_t config = {};
  config.mode = static_cast<i2s_mode_t>(I2S_MODE_MASTER | I2S_MODE_RX);
  config.sample_rate = static_cast<int>(kSampleRateHz);
  config.bits_per_sample = I2S_BITS_PER_SAMPLE_32BIT;
  config.channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT;
  config.communication_format = I2S_COMM_FORMAT_STAND_I2S;
  config.intr_alloc_flags = ESP_INTR_FLAG_LEVEL1;
  config.dma_buf_count = kDmaBufCount;
  config.dma_buf_len = kDmaBufLen;
  config.use_apll = false;
  config.tx_desc_auto_clear = false;
  config.fixed_mclk = 0;

  const esp_err_t installed = i2s_driver_install(static_cast<i2s_port_t>(kMicI2sPort), &config, 0, nullptr);
  if (installed != ESP_OK) {
    std::snprintf(error_, sizeof(error_), "i2s_driver_install(%s)", esp_err_to_name(installed));
    return false;
  }

  i2s_pin_config_t pins = {};
  pins.bck_io_num = kMicSckPin;
  pins.ws_io_num = kMicWsPin;
  pins.data_out_num = I2S_PIN_NO_CHANGE;
  pins.data_in_num = kMicSdPin;
  const esp_err_t pinned = i2s_set_pin(static_cast<i2s_port_t>(kMicI2sPort), &pins);
  if (pinned != ESP_OK) {
    i2s_driver_uninstall(static_cast<i2s_port_t>(kMicI2sPort));
    std::snprintf(error_, sizeof(error_), "i2s_set_pin(%s)", esp_err_to_name(pinned));
    idleClocks();
    return false;
  }

  driverRateHz_ = static_cast<uint32_t>(i2s_get_clk(static_cast<i2s_port_t>(kMicI2sPort)));
  if (driverRateHz_ == 0) {
    driverRateHz_ = kSampleRateHz;
  }
  installed_ = true;
  return true;
}

void Microphone::uninstall() {
  if (installed_) {
    i2s_stop(static_cast<i2s_port_t>(kMicI2sPort));
    i2s_driver_uninstall(static_cast<i2s_port_t>(kMicI2sPort));
    installed_ = false;
  }
  pendingLen_ = 0;
  idleClocks();
}

void Microphone::idleClocks() {
  if (installed_) {
    return;
  }
  // GPIO 34 is input-only. Leave SD alone; there is no internal pulldown on it.
  driveLow(kMicSckPin);
  driveLow(kMicWsPin);
}

void Microphone::pendingClear() {
  pendingLen_ = 0;
}

size_t Microphone::readRawFrames(int32_t* slot0, int32_t* slot1, size_t frames, uint32_t timeoutMs) {
  if (!installed_ || slot0 == nullptr || slot1 == nullptr || frames == 0) {
    return 0;
  }
  const uint32_t started = millis();
  size_t done = 0;
  while (done < frames) {
    if (millis() - started > timeoutMs) {
      break;
    }
    uint8_t frame[8];
    while (pendingLen_ < sizeof(frame)) {
      size_t just = 0;
      const uint32_t slice = 20;
      const esp_err_t err = i2s_read(static_cast<i2s_port_t>(kMicI2sPort), pending_ + pendingLen_,
                                     sizeof(frame) - pendingLen_, &just, pdMS_TO_TICKS(slice));
      if (err != ESP_OK) {
        std::snprintf(error_, sizeof(error_), "i2s_read(%s)", esp_err_to_name(err));
        return done;
      }
      if (just == 0) {
        break;
      }
      pendingLen_ += just;
    }
    if (pendingLen_ < sizeof(frame)) {
      break;
    }
    int32_t first = 0;
    int32_t second = 0;
    std::memcpy(&first, pending_, sizeof(first));
    std::memcpy(&second, pending_ + 4, sizeof(second));
    pendingLen_ = 0;
    slot0[done] = first;
    slot1[done] = second;
    ++done;
  }
  return done;
}

size_t Microphone::readPcm(int16_t* destination, size_t sampleCount, uint32_t timeoutMs) {
  if (destination == nullptr || sampleCount == 0) {
    return 0;
  }
  const uint32_t started = millis();
  size_t produced = 0;
  while (produced < sampleCount) {
    const uint32_t elapsed = millis() - started;
    if (elapsed > timeoutMs) {
      break;
    }
    int32_t slot0 = 0;
    int32_t slot1 = 0;
    const size_t got = readRawFrames(&slot0, &slot1, 1, timeoutMs - elapsed);
    if (got == 0) {
      break;
    }
    const int32_t selected = slot_ == 1 ? slot1 : slot0;
    destination[produced++] = pcm16FromI2sSlot(selected, shift_);
  }
  return produced;
}
