# Power

The ESP32 is USB-C powered. The MAX98357A `VIN` pin is not connected. Leave it that way until the checks below have been done on this specific board.

`AMP_ACK` does not measure voltage or current. It is a boot-scoped software unlock so a speaker command cannot start the I2S clocks by accident. Resetting the ESP32 locks the speaker again.

## Amplifier supply

From the MAX98357A/MAX98357B datasheet (Analog Devices, Rev 16):

- Supply range 2.5 V to 5.5 V.
- Undervoltage lockout typical 1.8 V.
- Quiescent current about 2.75 mA typical at 5 V with no load. The speaker current is the part that matters.
- About 3.2 W into 4 Ω at 5 V, 10% THD+N, 12 dB gain, as a datasheet output-power figure. A different gain pin setting and an unknown speaker change the real power.
- Logic-high on BCLK, LRCLK, and DIN is 1.3 V minimum, so 3.3 V ESP32 outputs are in range when the amplifier is powered.
- The part can emit a large DC voltage if LRCLK stops while BCLK keeps running. The firmware stops the I2S peripheral as a unit and then drives BCLK, LRCLK, and DIN low together.

Do not power this module from the ESP32 3.3 V pin. That pin is the board LDO output. The radio already uses a large share of it, and a class-D stage into a low-impedance driver will pull far more than a few milliamps on peaks.

## Why the board 5 V pin is not assumed safe

Cheap ESP32 boards label a pin `5V` or `VIN` and route USB VBUS to it through a diode, a polyfuse, or a direct copper pour. Which one you have changes how much current the speaker may draw before the ESP32 browns out or the host port trips. USB itself is often budgeted around 500 mA unless the supply is known to allow more. A 4 Ω class-D load at 5 V can ask for peaks above that even when average power is modest.

Until the board is identified:

1. Read the module marking and the USB-serial chip. Write them down.
2. With only USB connected and the amplifier still unpowered, measure DC voltage from the pin you intend to use to GND. Note the silkscreen name exactly.
3. Find that board's schematic, or trace whether the pin is VBUS, a diode-dropped VBUS, or an input to the 3.3 V regulator. A pin that is only a regulator input must not be treated as a 5 V source.
4. Prefer a separate 5 V supply for amplifier VIN, 1 A or more, with its ground tied to ESP32 ground. A bench supply with a current limit set near 0.4 A is a good first connection.
5. If you later use the board pin, watch for an ESP32 brownout reset (`Brownout detector was triggered` on serial) the moment audio starts. That is the supply collapsing. Unplug amplifier VIN from the board pin and use a separate supply.

Connecting ESP32 GPIO highs into an unpowered MAX98357A can partially power the chip through its input protection diodes. That is why speaker clocks stay off, and the three lines are held low, until `AMP_ACK`. Send `AMP_ACK` only when VIN is already at a legal voltage.

## Speaker

Measure resistance across the two speaker wires with the amplifier disconnected. A typical voice coil reads a bit under its nominal impedance. Do not use the beep function of a meter that applies a high voltage, and do not measure while the amplifier is connected.

There is no verified power rating for this Google Home Mini driver in the project. An iFixit comment calls a Home Mini driver 4 Ω. The EDN teardown shows the original product amp as a TI TAS5720, which is a different electrical environment. Start at volume 8. Raise it only after the tone is clean, and use `VOLUME n CONFIRM` above 25.

Short-circuit protection inside the MAX98357A is not a licence to ground an output. `SPK+` and `SPK-` connect to the speaker terminals only.

## Software limits

- Stored volume defaults to 8% when NVS is empty.
- Values 26 through 100 are rejected unless the command is `VOLUME n CONFIRM` or the server sends `"confirm": true`.
- Test tones fade in and out over 10 ms and are sine waves, not DC.
- Each speaker command writes silence, stops both clocks together, and drives the three GPIO lines low before it returns.
- The brownout detector stays enabled. Do not defeat it to hide a weak supply.

## TSR223

Unused. No pin of that module should be tied to the ESP32 or the amplifier until its markings are read. A misidentified regulator can put the wrong voltage on VIN.
