# Bench test

Do these in order. The microphone test is valid with the amplifier VIN still disconnected. The speaker test is not.

A passing host check or a successful `pio run` does not mean this procedure has been done.

## 1. Identify the board

Confirm the module is a classic ESP32 and note the USB-serial chip and the 5 V pin silkscreen. Details are in [WIRING.md](WIRING.md) and [POWER.md](POWER.md).

## 2. Flash and open the console

From `firmware/esp32-smart-speaker`:

```bash
pio run -e esp32dev -t upload
pio device monitor -b 115200
```

Expected first lines:

- `esp32-smart-speaker 0.1.0`
- `Chip ESP32`
- The power checklist
- `HELP` text

If the chip line is not `ESP32`, stop.

## 3. Microphone

Amplifier VIN still open. Speak, or tap the microphone, during the capture.

```text
STATUS
MIC_TEST 2000
```

A useful result looks like this:

- `Microphone I2S1 up` and a bit clock target of 1024000 Hz.
- Four raw frames. One slot's hex words change when you speak. The other is quieter or near zero.
- The selected slot (default 0, because L/R is grounded) shows a higher RMS while you speak than it does in a quiet room.
- DC is near zero, not stuck at ±32767.

If energy is only on slot 1:

```text
MIC_SLOT 1
MIC_TEST 2000
```

If the words are shifted down into the low bytes (for example `0x00012345` rather than `0x12345600`):

```text
MIC_SHIFT 8
MIC_TEST 2000
```

`SHIFT` 16 matches a 24-bit sample left-aligned in the 32-bit slot. `SHIFT` 8 matches a 24-bit sample sitting in the low 24 bits.

Then store a clip and leave it in RAM:

```text
RECORD 2000
```

`RECORD` prints the same kind of level line. The clip is what `PLAYBACK` and `UPLINK` use.

## 4. Power the amplifier

Follow [POWER.md](POWER.md). VIN in range, grounds joined, speaker across the bridge outputs only, `SD_MODE` enabled on the module.

## 5. Tone, then the recording

```text
AMP_ACK
VOLUME 8
SPEAKER_TEST
PLAYBACK
```

Expected:

- A short statement that I2S0 is up, with bit clock target 512000 Hz.
- A quiet 440 Hz tone for about one second, then silence. The console says the clocks were stopped.
- `PLAYBACK` plays the clip from step 3 at the same volume.

`SPEAKER_TEST 1000 500` is a 1 kHz tone for half a second, still at the current volume. Stay at 8% until that tone is clean. Volume above 25 sounds like `VOLUME 40 CONFIRM`.

`STOP` during a tone or a capture ends it and forces the lines low.

## 6. Optional duplex probe

```text
DUPLEX_PROBE
```

This installs the speaker and the microphone together for about 300 ms while the speaker writes silence. It answers only "did both drivers install and stay up?" It does not mean full-duplex audio is ready for the Discord bridge. The normal `RECORD` / `PLAYBACK` path remains half-duplex. If the second `i2s_driver_install` fails, the printed error is the result; do not keep retrying at high volume.

## 7. Wi-Fi and the socket

```text
WIFI_SSID lab-ap
WIFI_PASS secret
WIFI_CONNECT
WIFI_STATUS
WS_HOST 203.0.113.10
WS_PORT 8080
WS_PATH /speaker
WS_CONNECT
WS_STATUS
UPLINK
```

`WIFI_STATUS` prints the SSID, whether a password is stored, and the IP address. It does not print the password. `WS_CONNECT` should log a connection and the firmware sends a `hello` text frame. `UPLINK` sends the last recording as one `audio_start`, binary s16le chunks, and `audio_end`.

Server playback requires `AMP_ACK` in this boot and the JSON described in [PROTOCOL.md](PROTOCOL.md). While a recording is running, downlink audio is dropped on purpose.

## 8. What not to claim afterwards

Write down what you heard and the `MIC_TEST` numbers. That is the hardware result. The repository build only shows that this source compiled for `esp32dev`.
