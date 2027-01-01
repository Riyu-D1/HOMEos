# HOMEos Mini speaker case

106 mm finned cube for the Google Home Mini Gen 1 driver, ESP32, MAX98357A and INMP441 already on hand. The front opening is Ø70 mm. Side fins, the orange top disc and the two-tier plinth follow [the styling reference](reference/look.png).

## What changed from the previous case

The collar sits on the front of the straight drum. The stopper length is taken from the measured 25 mm driver depth. The ESP32 USB-C port opens through the back plate, so a normal straight cable plugs in directly. No USB pigtail, jack cradle or extra board is required.

The stopper bridge reaches the leg inserts and has matching screw holes. The printed TPU pad is 2.80 mm so the preload stays between 8% and 60% across the driver and print tolerance. The collar, baffle seat and clamp test use the tab angles measured from the driver photo.

## Stopper assumption

`STOPPER_DEPTH` is **19.85 mm**. That is the distance from the collar's back edge to the inner face of the stopper bridge.

It is calculated, not taken from the earlier 14.4 mm note:

- driver depth 25.0 mm
- collar height 7.0 mm, starting at the driver front face
- 1.85 mm installed thickness of the 2.80 mm TPU pad, 33.9% compression

25.0 − 7.0 + 1.85 = 19.85 mm. The 14.4 mm figure only matched a collar that had been set back onto the taper.

The tolerance sweep covers ±0.5 mm on driver depth and ±0.2 mm on the printed leg length. Across those 15 cases the pad gap stays between 1.15 mm and 2.55 mm. Compression stays between 8.9% at the loose end and 58.9% at the tight end. The pad is a printed TPU part.

## Files

```sh
python -m pip install -r requirements.txt
python case.py
python render.py
```

`case.py` writes STEP and STL files to `out/`, then runs `verify.py`. Both formats use the print pose, with Z=0 on the bed. `assembly.step` is the installed assembly. `fit_report.json` stores the check results. `render.py` writes `assembly.png`, `exploded.png`, `section.png` and `collar_front.png`.

Print `clamp_test.stl` and `stopper_bridge.stl` first. The clamp test is a 0.60 mm ring, three 0.20 mm layers, with the Ø87.2 mm bore and the four tab notches. Slide it onto the drum, rotate the driver until the tabs enter the notches, then print the full collar and bridge and check the 19.85 mm stopper against the real driver.

## Interfaces

| Interface | Geometry |
|---|---|
| Driver | Ø86.6 mm straight drum for the first 7.5 mm, then a taper to about Ø70 mm. Total depth 25.0 mm. Four front screw tabs stand up to 1.5 mm past the drum. |
| Collar | Ø87.2 mm bore, 7.0 mm tall, 2.5 mm wall. It covers the drum from the front face to 0.5 mm before the taper starts. Four notches, 16.4 mm wide and 2.4 mm deep, clear the tabs. Local pads keep 1.8 mm of wall at each notch. Four ears take M3 screws forward into the baffle. |
| Tab clocking | `measure_tabs.py` fits the drum edge and the four bright hole discs on `reference/driver-front.jpg`. Hole centres are upper (1123.09, 334.16), left (573.79, 624.80), lower (734.22, 1104.01) and right (1417.07, 879.08) px. The hole-circle radius is 39.0 mm. Photo angles, before clocking, are 72.49°, 163.13°, 233.89° and 343.31°. Gaps around the circle are 90.64°, 70.76°, 109.42° and 89.18°. Neighbour chords are 55.24, 44.92, 63.91 and 55.04 mm, and the diagonals are 76.67 and 78.29 mm. Notches sit at 187.49°, 278.13°, 348.89° and 98.31° from +X toward +Z, clocked 115° so the pads clear the ears, gussets and legs. A 7.0 mm tab gauge has 6.06° of slack on each side of a notch. |
| Gasket | 1.5 mm TPU, Ø81.0 / Ø77.6 mm, between the driver face and the baffle around the Ø70 mm opening. Installed height 1.35 mm. |
| Stopper | Two legs from the collar back, bridge across the magnet, 2.80 mm TPU pad. Bridge inner face is 19.85 mm behind the collar back. Rigid gap to the driver is 1.85 mm. The bridge reaches radius 54.6 mm and the screw holes line up with the leg inserts at radius 50.6 mm. |
| ESP32 | 56 × 29 × 14 mm, USB-C facing the back plate. Mouth at the recess floor. Antenna end is 19.5 mm from the driver. 40 mm was not possible while keeping the USB-C port reachable with a straight cable, so USB access was kept. |
| USB-C | Back-plate opening 11.0 × 5.0 mm with an 18 × 10 mm recess. A straight plug with a 12.0 × 6.5 mm overmold seats in the recess, and the 8.4 × 2.6 × 6.6 mm shell enters the port. |
| Amp and mic | MAX98357A in the rear bay. INMP441 under the roof, port aligned with the Ø1.5 mm hole. |
| Chamber | Divider at Y=12 mm, with a slot for the ESP32 and a wire feedthrough. Seal the divider edge, the slot and the feedthrough. |

## Print setup

Bambu Lab, 0.4 mm nozzle, 0.20 mm layers, PLA or PETG for rigid parts. TPU gasket and pad at 0.10 mm layers, 100% infill. The only supports are under the four collar ears. Those ledges are outside the ring and reachable from the side. Do not put supports in the bore, the notches, the screw holes or the insert bosses.

| Part | Qty | Face on the bed | Supports |
|---|---:|---|---|
| `chassis` | 1 | Bottom, fins vertical | None |
| `front_baffle` | 1 | Visible front, insert holes up | None |
| `roof` | 1 | Inside face, disc recess up | None |
| `divider` | 1 | Broad face, 3 mm thick | None |
| `clamp_ring` | 1 | Collar front face, legs up | Outer ear ledges only |
| `clamp_test` | 1 | Flat ring, 0.60 mm | None |
| `stopper_bridge` | 1 | Pad face down | None |
| `stopper_pad` | 1 | Flat, TPU | None |
| `gasket` | 1 | Flat, TPU | None |
| `rear_rail_left`, `rear_rail_right` | 1 each | Blind ends down, holes up | None |
| `back_plate` | 1 | Inside face, USB recess up | None |
| `esp_sled` | 1 | Back face of the cradle | None |
| `amp_pocket` | 1 | Pocket up | None |
| `mic_pocket` | 1 | Rim down | None |
| `top_disc` | 1 | Underside | None |
| `plinth` | 1 | Large tier down | None |
| `driver_fit_test_ring` | 1 optional | Front face, groove up | None |

## Hardware already on hand

Every screw is an ordinary M3 screw. The inserts are M3 heat-set inserts for the Ø4.0 mm holes. No M2 screw is used.

| Quantity | Item | Length and engagement | Where it goes |
|---:|---|---|---|
| 4 | M3 screw | 10 mm. Through the 5.0 mm ear, 5.0 mm into the insert. | Collar ears into the baffle inserts. Fit these before the stopper bridge. A 6 mm screwdriver shaft reaches each head from behind the ear only while the bridge is still off. With the bridge fitted, the shaft clips the bridge at two of the collar screws. |
| 2 | M3 screw | 10 mm. Through the 5.0 mm bridge, 5.0 mm into the insert. | Stopper bridge into the leg inserts. A 6 mm shaft reaches each head from behind the bridge. |
| 4 | M3 countersunk screw | 6 mm. Through the 3.0 mm back plate, 3.0 mm into the insert. | Back plate into the rear-rail inserts. A 6 mm shaft reaches each head from behind the plate. |
| 4 | M3 heat-set insert | 5 mm long, Ø4.0 mm hole, 5.2 mm deep | Front baffle, for the collar screws |
| 4 | M3 heat-set insert | 5 mm long, Ø4.0 mm hole | Rear rails, for the back-plate screws |
| 2 | M3 heat-set insert | 5 mm long, Ø4.0 mm hole, 5.2 mm deep | Stopper legs, for the bridge screws |
| 1 | TPU gasket | 1.5 mm free, 1.35 mm installed | Baffle groove |
| 1 | TPU pad | 2.80 mm free, 1.85 mm installed | Between the magnet and the bridge |
| As needed | Neutral-cure RTV, speaker wire, electronics tape | — | Chamber seal, wiring, board retention |

Also used, and already on hand: Google Home Mini Gen 1 driver, ESP32 dev board, MAX98357A, INMP441, and a straight USB-C cable. No USB extension, pigtail or extra connector is used.

## Assembly

1. Print the clamp test and the stopper bridge. Confirm the Ø87.2 mm bore and the tab notches on the drum, and the 19.75 mm stopper depth on the real 25 mm driver. Heat-set the ten inserts.
2. Put the TPU gasket in the baffle groove. Seat the driver on the four stops and rotate it until the four front tabs sit in the baffle notches. Slide the collar on from the rear, lining the collar notches up with the same tabs. Fit the four M3 × 10 collar screws from behind the ears before the stopper bridge goes on. A 6 mm screwdriver clips the bridge at two of those collar screws if the bridge is already fitted. Then stick the 2.80 mm TPU pad to the bridge and screw the bridge to the legs with the two M3 × 10 screws. The pad should hold the driver without bending the frame.
3. Set the front module on the chassis. Lower the divider straight down. The bridge ends at Y=−14.15 mm and the divider starts at Y=12 mm, so the drop-in path is clear. Route the speaker wires from the driver, behind the bridge, through the feedthrough, and on to the amplifier. Seal the divider perimeter, the ESP32 slot and the feedthrough with RTV.
4. Slide the ESP32 in from the rear, antenna first, through the divider slot, and seat it in the sled with the USB-C mouth at the back opening. Place the amplifier in its pocket. Fit the rear rails and the back plate, then the four M3 × 6 screws. A straight USB-C cable plugs in from behind.
5. Fit the microphone under the roof, seal the roof, and add the orange disc. Set the cube on the plinth.

Driver service means opening the front RTV seam. Check the physical USB plug, the stopper preload and the chamber seal before leaving the cabinet closed.

## Check results

`python case.py` completed and all 77 checks in `fit_report.json` passed.

- Collar bore 87.2 mm, height 7.0 mm, radial clearance to the driver 0.30 mm. Collar back is 0.5 mm before the drum ends. Tab notches are 16.4 mm wide and 2.4 mm deep, and the bore stays 87.2 mm between them.
- Tab check builds the tabs at the measured photo angles and rotates the driver. Best rotation 245.0°. Worst tab clearance at that rotation: 6.06°, 4.61 mm at the bore. Radial clearance past the 1.5 mm tab stick-out: 0.90 mm. Among rotations that still fit, the tightest clearance is 0.05 mm. Notch pads clear the ears, gussets and legs by 6.55 mm.
- Stopper depth 19.85 mm. Driver to rigid bridge 1.85 mm. Pad compression 33.9%. Tolerance sweep: gap 1.15–2.55 mm, compression 8.9–58.9%.
- Bridge screw holes line up with the leg inserts. Pin overlap 0 mm³ on all 10 fasteners.
- A 6 mm screwdriver shaft reaches all 10 screws in the assembly order, with 0 mm³ overlap. With the bridge already fitted, the shaft clips the bridge at two collar screws, 0.129 mm³ each.
- Driver gauge, including 1.5 mm tab stick-out, overlap with rigid parts: 0 mm³.
- Straight USB-C plug, 12.0 × 6.5 mm overmold, approach and seated overlap: 0 mm³. Mouth and recess floor are both at Y=51.6 mm.
- Antenna end to driver frame: 19.5 mm. The 40 mm target was not reached.
- Insertion sweeps for the gasket, driver, collar, bridge, front module, divider, amplifier, ESP32, rear rails, back plate, microphone, roof and plinth: 0 mm³.
- Wire path from the driver to the amplifier, 2.4 mm diameter: 0 mm³ overlap. A second clash against the reimported STEP parts was also clear.
- Sealed chamber: 428.54 ml with the drum-and-taper driver, 410.10 ml with a full Ø86.6 × 25 mm cylinder. Both stay closed. Without the seals the cavity opens to 1200.72 ml. A tessellated mesh of the same sealed solid measured 428.65 ml.
- Minimum sampled rigid wall: 1.6 mm. Collar wall at the notches: 1.799 mm. TPU gasket 1.5 mm, pad 2.80 mm, clamp test 0.6 mm.
- Collar print pose: 410.85 mm² of outer ear ledge needs support. Every other part has 0 mm² of unsupported overhang in its exported pose.
