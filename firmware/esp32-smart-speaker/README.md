# ESP32 Google Home Mini speaker

Bring-up firmware for a classic ESP32, a MAX98357A I2S amplifier, an INMP441-style microphone, and the original Google Home Mini speaker driver. Serial commands exercise the microphone and the speaker. A plain WebSocket client is ready for the Oracle host that runs the Discord bot. The ESP32 does not speak Discord.

This tree was compiled with PlatformIO for `esp32dev`. It has not been flashed to the bench hardware, and a successful compile is not a hardware test.

## What the firmware does

- Captures 16 kHz mono PCM from the microphone on I2S1.
- Plays 16 kHz mono PCM on I2S0, duplicated into both amplifier slots, with software volume.
- Keeps the two I2S controllers independent. The original ESP32 has one audio PLL, so neither port uses it.
- Holds the amplifier clock and data pins low until `AMP_ACK`.
- Stores Wi-Fi and WebSocket settings in NVS. The amplifier acknowledgement is not stored and is cleared by every reset.
- Talks to a future server with text JSON control frames and binary little-endian s16le audio. See [docs/PROTOCOL.md](docs/PROTOCOL.md).

Normal record and playback are half-duplex: starting the microphone stops the speaker, and starting the speaker stops the microphone. `DUPLEX_PROBE` is the only path that installs both drivers, and it only reports whether that succeeded.

## Layout

```
firmware/esp32-smart-speaker/
  platformio.ini
  include/config.h
  lib/audio_core/          portable PCM and JSON helpers
  src/                     firmware
  host/check.cpp           host checks for the portable helpers
  docs/                    wiring, power, test, protocol, troubleshooting
```

GPIO numbers live in `include/config.h` and match the soldered wiring.

## Power, before any speaker command

Read [docs/POWER.md](docs/POWER.md) before connecting the amplifier VIN pin. The MAX98357A supply range in its datasheet is 2.5 V to 5.5 V. The ESP32 board's 5 V pin is not a known power source until the board is identified. `AMP_ACK` only records that you decided to proceed. It does not measure anything.

`SPK+` and `SPK-` go to the speaker and nowhere else. Do not ground either one.

Default volume is 8%. `VOLUME` above 25 requires `CONFIRM`.

## Build

PlatformIO, Arduino-ESP32 2.0.x, from this directory:

```bash
pio run -e esp32dev
```

The pinned platform is `espressif32@6.9.0` (`board = esp32dev`). If `pio` is not on your path, use a Python 3.12 virtual environment. PlatformIO 6.2 did not install cleanly under the machine's default Python 3.14 during development:

```bash
python3.12 -m venv .venv
.venv/bin/pip install platformio
.venv/bin/pio run -e esp32dev
```

Host checks, with no device attached:

```bash
c++ -std=c++17 -I lib/audio_core host/check.cpp \
  lib/audio_core/audio_dsp.cpp lib/audio_core/protocol.cpp \
  -o /tmp/speaker-host-check
/tmp/speaker-host-check
```

## Upload

Use a USB-C cable that carries data. Charge-only cables enumerate nothing.

```bash
pio run -e esp32dev -t upload
pio device monitor -b 115200
```

If the upload fails at a higher speed, use the `esp32dev-slow` environment (`upload_speed = 115200`):

```bash
pio run -e esp32dev-slow -t upload
```

Many AliExpress ESP32 boards use a CH340 or CP210x USB-UART. macOS may need that vendor's driver before a port appears. If esptool cannot enter the bootloader, hold BOOT, tap EN or RST, then release BOOT.

The first serial lines print the chip model. This image and this wiring are for a classic ESP32. GPIO 22 and GPIO 25 are not available on an ESP32-S3. If the banner does not say `ESP32`, stop and do not treat a wrong-chip boot as a wiring fault.

Flash mode in this project is the `esp32dev` default (DIO, 4 MB). If the chip is detected but the application never prints the banner, see [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

## First serial session

Monitor at 115200 8N1. The amplifier should still have VIN disconnected for the microphone test.

```text
HELP
STATUS
MIC_TEST 2000
```

Speak during `MIC_TEST`. Then work through [docs/POWER.md](docs/POWER.md). Only after that:

```text
AMP_ACK
VOLUME 8
SPEAKER_TEST
RECORD 2000
PLAYBACK
```

`STOP` aborts a capture or a tone. Step-by-step expectations are in [docs/TESTING.md](docs/TESTING.md). Wiring notes are in [docs/WIRING.md](docs/WIRING.md).

## Wi-Fi and the Oracle socket

```text
WIFI_SSID your-network
WIFI_PASS your-password
WIFI_CONNECT
WIFI_STATUS
WS_HOST 203.0.113.10
WS_PORT 8080
WS_PATH /speaker
WS_CONNECT
```

The password is echoed as you type because the USB serial monitor is local, and `STATUS` does not print it back. `UPLINK` sends the last recording. Playback from the server is half-duplex and is refused until `AMP_ACK`. TLS (`wss`) is not implemented; put TLS on the server or a proxy and let the ESP32 use plain `ws` on a network you trust.

## Clock choices that are easy to get wrong

| Bus | Controller | Frame | Bit clock at 16 kHz |
| --- | --- | --- | --- |
| INMP441 microphone | I2S1 RX master | 32-bit stereo, Philips | 1.024 MHz (64 x fs, required by the INMP441) |
| MAX98357A amplifier | I2S0 TX master | 16-bit stereo, Philips | 512 kHz (32 x fs, a ratio the MAX98357A accepts) |

The microphone's L/R pin is grounded, so its data is in the left slot. The firmware still reads both 32-bit slots. `MIC_SLOT` selects which one becomes PCM. A shift of 16 keeps the top 16 bits of a 24-bit value that is left-aligned in the 32-bit slot.

512 kHz is not the 256 kHz BCLK case that has extra MAX98357A startup rules. Both slots of the amplifier carry the same sample, so left, right, and left/2+right/2 hardware channel select all play the mono signal, as long as `SD_MODE` is out of shutdown.
