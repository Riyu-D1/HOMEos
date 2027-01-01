# HOMEos Mini speaker case

106 mm finned cube for the Google Home Mini Gen 1 driver, ESP32, MAX98357A and INMP441 already on hand. The front opening is Ø70 mm. Side fins, the orange top disc and the two-tier plinth follow [the styling reference](reference/look.png).

## What changed from the previous case

The collar now sits on the front of the straight drum. The stopper length is taken from the measured 25 mm driver depth. The ESP32 USB-C port opens through the back plate, so a normal straight cable plugs in directly. No USB pigtail, jack cradle or extra board is required.

## Stopper assumption

`STOPPER_DEPTH` is **18.85 mm**. That is the distance from the collar's back edge to the inner face of the stopper bridge.

It is calculated, not taken from the earlier 14.4 mm note:

- driver depth 25.0 mm
- collar height 7.0 mm, starting at the driver front face
- 0.85 mm installed thickness of the 1.0 mm TPU pad

25.0 − 7.0 + 0.85 = 18.85 mm. The 14.4 mm figure only matched a collar that had been set back onto the taper. After a test fit, change `STOPPER_DEPTH` in `case.py` if the real driver is not 25.0 mm deep, then reprint the collar legs and the bridge.

The four unused front screw tabs on the driver were not dimensioned. The Ø87.2 mm collar bore is the ring that already fitted. If a tab stands outside that bore, stop and relieve the collar before printing the cabinet.

## Files

```sh
python -m pip install -r requirements.txt
python case.py
python render.py
```

`case.py` writes STEP and STL files to `out/`, then runs `verify.py`. Both formats use the print pose, with Z=0 on the bed. `assembly.step` is the installed assembly. `fit_report.json` stores the check results. `render.py` writes `assembly.png`, `exploded.png` and `section.png`.

Print `clamp_test.stl` and `stopper_bridge.stl` first. The clamp test is a 0.60 mm ring, three 0.20 mm layers, with the Ø87.2 mm bore. Slide it onto the drum, then print the full collar and bridge and check the 18.85 mm stopper against the real driver.

## Interfaces

| Interface | Geometry |
|---|---|
| Driver | Ø86.6 mm straight drum for the first 7.5 mm, then a taper to about Ø70 mm. Total depth 25.0 mm. |
| Collar | Ø87.2 mm bore, 7.0 mm tall, 2.5 mm wall. It covers the drum from the front face to 0.5 mm before the taper starts. Four ears take M3 screws forward into the baffle. |
| Gasket | 1.5 mm TPU, Ø81.0 / Ø77.6 mm, between the driver face and the baffle around the Ø70 mm opening. Installed height 1.35 mm. |
| Stopper | Two legs from the collar back, bridge across the magnet, 1.0 mm TPU pad. Bridge inner face is 18.85 mm behind the collar back. Rigid gap to the driver is 0.85 mm. |
| ESP32 | 56 × 29 × 14 mm, USB-C facing the back plate. Mouth at the recess floor. Antenna end is 19.5 mm from the driver. 40 mm was not possible while keeping the USB-C port reachable with a straight cable, so USB access was kept. |
| USB-C | Back-plate opening 11.0 × 5.0 mm with an 18 × 10 mm recess. A straight plug shell of 8.4 × 2.6 × 6.6 mm enters with no collision. |
| Amp and mic | MAX98357A in the rear bay. INMP441 under the roof, port aligned with the Ø1.5 mm hole. |
| Chamber | Divider at Y=12 mm, with a slot for the ESP32 and a wire feedthrough. Seal the divider edge, the slot and the feedthrough. |

## Print setup

Bambu Lab, 0.4 mm nozzle, 0.20 mm layers, PLA or PETG for rigid parts. TPU gasket and pad at 0.10 mm layers, 100% infill. The only supports are under the four collar ears. Those ledges are outside the ring and reachable from the side. Do not put supports in the bore, the screw holes or the insert bosses.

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

| Quantity | Item | Use |
|---:|---|---|
| 1 | Google Home Mini Gen 1 driver | Front speaker |
| 1 | ESP32 dev board, 56 × 29 × 14 mm | USB-C through the back plate |
| 1 | MAX98357A | Amplifier |
| 1 | INMP441 | Microphone |
| 4 | M3 × 10 mm screws | Collar ears into baffle inserts. 5 mm ear, 5 mm engagement. |
| 2 | M3 × 10 mm screws | Stopper bridge into the leg inserts |
| 4 | M3 × 6 mm countersunk screws | Rear plate |
| 10 | M3 heat-set inserts for Ø4.0 mm holes, 5 mm long | 4 baffle, 4 rear rails, 2 stopper legs |
| 1 | Straight USB-C cable | Plugs directly into the ESP32 |
| As needed | Speaker wire, neutral-cure RTV, electronics tape | Wiring, chamber seal, board retention |

No USB extension, pigtail or extra connector is used.

## Assembly

1. Print the clamp test and the stopper bridge. Confirm the Ø87.2 mm bore on the drum and the 18.85 mm stopper depth on the real 25 mm driver. Heat-set the inserts.
2. Put the TPU gasket in the baffle groove. Seat the driver on the four stops. Slide the collar on from the rear and fit the four M3 × 10 screws. Stick the TPU pad to the bridge and screw the bridge to the legs. The pad should hold the driver without bending the frame.
3. Set the front module on the chassis. Lower the divider straight down. The bridge ends at Y=−15.05 mm and the divider starts at Y=12 mm, so the drop-in path is clear. Route the speaker wires through the feedthrough. Seal the divider perimeter, the ESP32 slot and the feedthrough with RTV.
4. Slide the ESP32 in from the rear, antenna first, through the divider slot, and seat it in the sled with the USB-C mouth at the back opening. Place the amplifier in its pocket. Fit the rear rails and the back plate. A straight USB-C cable plugs in from behind.
5. Fit the microphone under the roof, seal the roof, and add the orange disc. Set the cube on the plinth.

Driver service means opening the front RTV seam. Check the physical USB plug, the stopper preload and the chamber seal before leaving the cabinet closed.

## Check results

`python case.py` completed and all 70 checks in `fit_report.json` passed.

- Collar bore 87.2 mm, height 7.0 mm, radial clearance to the driver 0.30 mm. Collar back is 0.5 mm before the drum ends.
- Stopper depth 18.85 mm. Driver to rigid bridge 0.85 mm. Pad compression 15%.
- Driver gauge overlap with rigid parts: 0 mm³.
- Straight USB-C plug overlap with the back plate: 0 mm³. Mouth and recess floor are both at Y=51.6 mm.
- Antenna end to driver frame: 19.5 mm. The 40 mm target was not reached.
- Divider drop-in overlap: 0 mm³.
- Sealed chamber: 429.58 ml with the drum-and-taper driver, 411.09 ml with a full Ø86.6 × 25 mm cylinder. Both stay closed. Without the seals the cavity opens to 1201.76 ml.
- Minimum sampled rigid wall: 1.6 mm. TPU gasket 1.5 mm, pad 1.0 mm, clamp test 0.6 mm.
- Collar print pose: 410.85 mm² of outer ear ledge needs support. Every other part has 0 mm² of unsupported overhang in its exported pose.
