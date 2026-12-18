#include "speaker.h"

#include <Arduino.h>
#include <cstdio>

#include "driver/gpio.h"
#include "driver/i2s.h"
#include "esp_err.h"

#include "audio_dsp.h"
#include "config.h"

namespace {

void driveLow(int pin) {
  gpio_reset_pin(static_cast<gpio_num_t>(pin));
  gpio_set_direction(static_cast<gpio_num_t>(pin), GPIO_MODE_OUTPUT);
  gpio_set_level(static_cast<gpio_num_t>(pin), 0);
}

}  // namespace

void Speaker::setError(const char* message) {
  std::snprintf(error_, sizeof(error_), "%s", message != nullptr ? message : "");
}

void Speaker::holdLinesLow() {
  // Hold BCLK, LRCLK, and DIN low together. The MAX98357A can produce a large
  // DC output if LRCLK stops while BCLK is still running, and a high level
  // into an unpowered amplifier can back-power it through its input diodes.
  driveLow(kAmpBclkPin);
  driveLow(kAmpLrclkPin);
  driveLow(kAmpDinPin);
}

bool Speaker::install() {
  if (installed_) {
    return true;
  }
  error_[0] = '\0';

  i2s_config_t config = {};
  config.mode = static_cast<i2s_mode_t>(I2S_MODE_MASTER | I2S_MODE_TX);
  config.sample_rate = static_cast<int>(kSampleRateHz);
  config.bits_per_sample = I2S_BITS_PER_SAMPLE_16BIT;
  config.channel_format = I2S_CHANNEL_FMT_RIGHT_LEFT;
  config.communication_format = I2S_COMM_FORMAT_STAND_I2S;
  config.intr_alloc_flags = ESP_INTR_FLAG_LEVEL1;
  config.dma_buf_count = kDmaBufCount;
  config.dma_buf_len = kDmaBufLen;
  config.use_apll = false;
  config.tx_desc_auto_clear = true;
  config.fixed_mclk = 0;

  const esp_err_t installed = i2s_driver_install(static_cast<i2s_port_t>(kSpeakerI2sPort), &config, 0, nullptr);
  if (installed != ESP_OK) {
    std::snprintf(error_, sizeof(error_), "i2s_driver_install(%s)", esp_err_to_name(installed));
    holdLinesLow();
    return false;
  }

  i2s_pin_config_t pins = {};
  pins.bck_io_num = kAmpBclkPin;
  pins.ws_io_num = kAmpLrclkPin;
  pins.data_out_num = kAmpDinPin;
  pins.data_in_num = I2S_PIN_NO_CHANGE;
  const esp_err_t pinned = i2s_set_pin(static_cast<i2s_port_t>(kSpeakerI2sPort), &pins);
  if (pinned != ESP_OK) {
    i2s_driver_uninstall(static_cast<i2s_port_t>(kSpeakerI2sPort));
    std::snprintf(error_, sizeof(error_), "i2s_set_pin(%s)", esp_err_to_name(pinned));
    holdLinesLow();
    return false;
  }

  driverRateHz_ = static_cast<uint32_t>(i2s_get_clk(static_cast<i2s_port_t>(kSpeakerI2sPort)));
  if (driverRateHz_ == 0) {
    driverRateHz_ = kSampleRateHz;
  }
  installed_ = true;
  return true;
}

void Speaker::uninstall() {
  if (installed_) {
    writeSilence(kSampleRateHz / 100);
    i2s_zero_dma_buffer(static_cast<i2s_port_t>(kSpeakerI2sPort));
    i2s_stop(static_cast<i2s_port_t>(kSpeakerI2sPort));
    i2s_driver_uninstall(static_cast<i2s_port_t>(kSpeakerI2sPort));
    installed_ = false;
  }
  holdLinesLow();
}

SpeakerWrite Speaker::writeMono(const int16_t* samples, size_t count, uint8_t volumePercent) {
  SpeakerWrite result{false, 0, 0};
  if (!installed_ || samples == nullptr || count == 0) {
    setError("speaker is not running");
    return result;
  }

  size_t offset = 0;
  while (offset < count) {
    int16_t mono[128];
    int16_t stereo[256];
    size_t chunk = count - offset;
    if (chunk > 128) {
      chunk = 128;
    }
    for (size_t i = 0; i < chunk; ++i) {
      mono[i] = applyVolume(samples[offset + i], volumePercent);
      if (mono[i] == 32767 || mono[i] == static_cast<int16_t>(-32768)) {
        ++result.clips;
      }
    }
    interleaveStereo(mono, chunk, stereo);

    const uint8_t* bytes = reinterpret_cast<const uint8_t*>(stereo);
    size_t remaining = chunk * 4;
    size_t sent = 0;
    bool failed = false;
    while (sent < remaining) {
      size_t wrote = 0;
      const esp_err_t err = i2s_write(static_cast<i2s_port_t>(kSpeakerI2sPort), bytes + sent,
                                      remaining - sent, &wrote, pdMS_TO_TICKS(200));
      if (err != ESP_OK || wrote == 0) {
        std::snprintf(error_, sizeof(error_), "i2s_write(%s)", esp_err_to_name(err));
        failed = true;
        break;
      }
      sent += wrote;
    }
    if (failed) {
      result.ok = false;
      return result;
    }
    offset += chunk;
    result.samples += chunk;
  }
  result.ok = true;
  return result;
}

bool Speaker::writeSilence(size_t sampleCount) {
  int16_t zeros[128] = {};
  size_t done = 0;
  while (done < sampleCount) {
    size_t chunk = sampleCount - done;
    if (chunk > 128) {
      chunk = 128;
    }
    const SpeakerWrite wrote = writeMono(zeros, chunk, 100);
    if (!wrote.ok) {
      return false;
    }
    done += chunk;
  }
  return true;
}
