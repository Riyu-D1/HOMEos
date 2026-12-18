# Wiring

The GPIO map is the soldered one. Do not move these signals to "more convenient" pins without a new firmware build and a check that the new pins are real outputs on the classic ESP32.

## Amplifier, MAX98357A module

| Module pin | ESP32 | Notes |
| --- | --- | --- |
| BCLK | GPIO 26 | I2S0 bit clock, master |
| LRC | GPIO 25 | I2S0 word clock |
| DIN | GPIO 22 | I2S0 data out |
| VIN | not connected | See [POWER.md](POWER.md) before connecting it |
| GND | GND | Common ground with the ESP32 |
| SPK+ | speaker + | Bridge output. Not ground |
| SPK- | speaker - | Bridge output. Not ground |

The firmware drives GPIO 26, 25, and 22 low from boot until a speaker command runs, and it returns them low when the command finishes. That is safer than leaving the lines floating into an unpowered amplifier. External 100 kΩ pulldowns from those three pins to GND are still worth adding if VIN will stay connected, because the pins float during reset before `setup()` runs.

No firmware pin is assigned to `SD_MODE` or `GAIN`. Do not borrow a new GPIO for them without revisiting the pin map.

`SD_MODE` has an internal pulldown, about 100 kΩ, and a low level shuts the amplifier down (Analog Devices MAX98357A/B datasheet, shutdown section and Table 5). Many breakout boards already pull `SD_MODE` up. If the pin on your module is floating, the chip stays in shutdown and the speaker stays silent no matter what the ESP32 clocks do. With a 5 V VIN, a 3.3 V logic high on `SD_MODE` selects the left word. The firmware writes the same sample to both words, so left, right, or (left/2 + right/2) all play the tone once the chip is out of shutdown.

`GAIN` left open is 9 dB typical on the bare IC. A breakout may strap it differently (3 dB, 6 dB, 9 dB, 12 dB, or 15 dB). Read the resistors on the module instead of assuming 9 dB. Software volume is the control this firmware actually changes.

## Microphone, INMP441-style module

| Module pin | ESP32 | Notes |
| --- | --- | --- |
| SCK | GPIO 14 | I2S1 bit clock, master |
| WS | GPIO 13 | I2S1 word select |
| SD | GPIO 34 | I2S1 data in. Input-only pin |
| VDD | 3.3 V | INMP441 supply is 1.8 V to 3.3 V. Do not use 5 V |
| GND | GND | |
| L/R | GND | Left-channel slot |

The INMP441 needs 64 SCK cycles in every stereo frame and presents 24-bit two's-complement data, MSB first, one clock after the start of its half-frame (TDK/InvenSense INMP441 datasheet). L/R low selects the left half. The firmware generates that 64-clock frame on I2S1 and converts the selected slot with a default right shift of 16.

`CHIPEN` must be high or the microphone stays powered down. Breakout boards usually tie `CHIPEN` to VDD on the PCB. A bare microphone with `CHIPEN` low or floating will produce silence. Confirm that connection if `MIC_TEST` shows clocks but no energy.

SD tri-states outside its active bits. The datasheet asks for a 100 kΩ pulldown on SD. GPIO 34 cannot provide an internal pulldown. If both I2S slots look like broadband noise, add that resistor from GPIO 34 to GND. That does not change the GPIO assignment.

The firmware idles SCK and WS low when the microphone driver is stopped.

## Speaker driver

Two wires only, to `SPK+` and `SPK-`.

The MAX98357A outputs are a bridge. Connecting either speaker terminal to GND, or shorting the two outputs, fights the bridge and can destroy the amplifier. The original Google Home Mini amplifier is a different part (a TI TAS5720, identified in the EDN teardown). Do not copy that board's supply or filter network onto this module.

An iFixit comment says the Home Mini driver is 4 Ω. That is not a measurement of this driver and it is not a manufacturer specification. Measure the voice-coil DC resistance with the speaker unplugged from the amplifier. DC resistance is lower than nominal impedance. If the reading is only a couple of ohms, keep the volume at the default for the first tones.

## Pins that are deliberately unused

| GPIO | Why it is not in this map |
| --- | --- |
| 0, 2, 12, 15 | Strap pins. Leaving them alone avoids boot-mode surprises |
| 6–11 | Connected to the module's SPI flash |
| 34 as an output | Input only. Legal for microphone data in, illegal as a clock or amp data pin |
| 25 and 26 as ADC channels | ADC2 is unavailable while Wi-Fi is on. These pins are digital I2S clocks here, which is fine |

## TSR223

Leave it unused. The part number is not identified, so its pinout and voltage are not known. Do not insert it between USB and the amplifier until the markings are read and the datasheet for that exact module is in hand.

## What "identify the ESP32 board" means

The metal can usually says `ESP32-WROOM-32`, `ESP32-WROOM-32D`, or `ESP32-WROVER`. This firmware expects one of the WROOM-class classic ESP32 modules.

Also read the USB-serial chip (CH340, CP2102, CP2104, CH9102) and the silkscreen next to the 5 V or VIN hole. Those markings are what the power check in [POWER.md](POWER.md) is asking for. Do not infer the 5 V pin's current rating from the words "development board".
