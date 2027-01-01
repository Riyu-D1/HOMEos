#!/usr/bin/env python3
"""HOMEos Mini speaker case. X right, Y back, Z up. Millimetres."""
from dataclasses import dataclass
from pathlib import Path

import cadquery as cq

OUT = Path(__file__).resolve().parent / "out"
CUBE = 106.0
FRONT, BACK, CENTRE = -CUBE / 2, CUBE / 2, CUBE / 2

# Measured driver. Straight drum, then a taper to the magnet.
DRIVER_FRAME, DRIVER_DEPTH, DRIVER_CONE = 86.6, 25.0, 38.0
DRUM_DEPTH, MAGNET_DIA = 7.5, 70.0
OPENING, SEAT = 70.0, 87.6
# Seat is only the gasket stand-off. The collar, not a deep seat, locates the drum.
SHOULDER, DRIVER_Y = -49.4, -48.9
SEAT_BACK = DRIVER_Y
DRIVER_REAR = DRIVER_Y + DRIVER_DEPTH
DRUM_END = DRIVER_Y + DRUM_DEPTH

ESP32 = (29.0, 56.0, 14.0)  # X width, Y length, Z thickness. USB faces +Y.
AMP, MIC = (20.0, 20.0, 6.0), (15.0, 15.0, 5.0)
# Straight USB-C plug gauges. Shell enters the receptacle; overmold stays in the recess.
USB_SHELL = (8.4, 2.6)
USB_OVERMOLD = (12.0, 6.5)
USB_SHELL_LEN = 6.6
USB_HOLE = (11.0, 5.0)
USB_RECESS = (18.0, 10.0)
USB_RECESS_DEPTH = 1.4

DIVIDER_WALL, MIN_WALL = 3.0, 1.6
FIN_COUNT, FIN_WIDTH, FIN_DEPTH = 35, 1.7, 3.0

GROOVE_R, GROOVE_W, GROOVE_D = 39.65, 3.0, 0.85
GASKET_W, GASKET_H = 1.7, 1.5
COMPRESSED_H = GROOVE_D + DRIVER_Y - SHOULDER
COMPRESSED_W = GASKET_W * GASKET_H / COMPRESSED_H

CLAMP_ID, CLAMP_HEIGHT, CLAMP_WALL = 87.2, 7.0, 2.5
CLAMP_FRONT = DRIVER_Y
CLAMP_BACK = CLAMP_FRONT + CLAMP_HEIGHT
# 2.80 mm printed TPU. Installed gap 1.85 mm, 33.9% compression at the
# nominal 25.0 mm driver depth. Across ±0.5 mm driver depth and ±0.2 mm
# leg print error the gap stays 1.15–2.55 mm: 8.9% compression at the
# loose end and 58.9% at the tight end.
PAD_THICKNESS, PAD_INSTALLED = 2.80, 1.85
# Bridge inner face behind the collar back. Derived from the 25 mm driver depth:
# 25.0 - 7.0 + 1.85 = 19.85. The earlier 14.4 mm figure matched a collar set
# back onto the taper, which this mount does not do.
STOPPER_DEPTH = DRIVER_DEPTH - CLAMP_HEIGHT + PAD_INSTALLED
BRIDGE_FACE = CLAMP_BACK + STOPPER_DEPTH
BRIDGE_DEPTH = 8.0
BRIDGE_BASE = 5.0
BRIDGE_HALF = 54.6  # covers the leg inserts at radius 50.6 mm and clears the roof
MAGNET_VENT = 8.0
LEG_WIDTH = 9.0
STOPPER_ANGLE = 55.0
# Front screw tabs measured on reference/driver-front.jpg by measure_tabs.py.
# Hole centres, full-resolution pixels: upper (1123.09, 334.16), left
# (573.79, 624.80), lower (734.22, 1104.01), right (1417.07, 879.08).
# Drum edge circle centre (991.44, 751.45) px, radius 487.11 px.
# Hole-circle radius 39.0 mm. Perspective is small: hole radii are 436–444 px.
# Photo angles, +X toward +Z, before clocking: 72.49, 163.13, 233.89, 343.31.
# Gaps around the circle: 90.64, 70.76, 109.42, 89.18 deg.
# Clocked 115 deg so the widened notch pads clear the collar ears, gussets
# and stopper legs. collar_front, viewed from the front, keeps the photo's CCW order.
TAB_MEASURED = (72.49, 163.13, 233.89, 343.31)
TAB_CLOCK = 115.0
TAB_ANGLES = tuple(round((angle + TAB_CLOCK) % 360.0, 2) for angle in TAB_MEASURED)
HOLE_PIXELS = {
    "upper": (1123.09, 334.16),
    "left": (573.79, 624.80),
    "lower": (734.22, 1104.01),
    "right": (1417.07, 879.08),
}
HOLE_CIRCLE_R = 39.0
TAB_STICKOUT = 1.5
# 7.0 mm gauge. The clear right-hand tab on the photo measures about 6.0 mm.
TAB_WIDTH = 7.0
# 16.4 mm at the 43.6 mm bore radius is 10.65 deg half-width. A 7.0 mm tab is
# 4.59 deg half-width, so each side has 6.06 deg of slack.
NOTCH_WIDTH = 16.4
NOTCH_DEPTH = 2.4
NOTCH_OUTER = CLAMP_ID / 2 + NOTCH_DEPTH
NOTCH_WALL = 1.8
COLLAR_OUTER = CLAMP_ID / 2 + CLAMP_WALL

INSERT_HOLE, INSERT_DEPTH, FRONT_SKIN = 4.0, 5.2, 1.6
EAR_THICKNESS = 5.0
EAR_FRONT = FRONT + FRONT_SKIN + INSERT_DEPTH
EAR_BACK = EAR_FRONT + EAR_THICKNESS
SCREW_RADIUS = 51.6
CLAMP_SCREWS = [
    (SCREW_RADIUS * sx / 2**0.5, CENTRE + SCREW_RADIUS * sz / 2**0.5)
    for sx in (-1, 1) for sz in (-1, 1)
]
COLLAR_SCREW = 10.0  # M3 x 10 through a 5 mm ear, 5 mm into the insert.

# Board as far back as a flush USB-C mouth allows, and up into the rear corner
# so the antenna end is as far from the driver as the cube permits.
ESP_USB_Y = BACK - USB_RECESS_DEPTH  # mouth flush with the recess floor
USB_CONNECTOR = (9.0, 7.0, 3.4)  # X, Y, Z. Mouth is the rear face of the envelope.
ESP_ORIGIN = (6.5, ESP_USB_Y - ESP32[1], 84.6)  # envelope min corner, antenna at ymin
USB_X = ESP_ORIGIN[0] + ESP32[0] / 2
USB_Z = ESP_ORIGIN[2] + ESP32[2] / 2
DIVIDER_Y0 = 12.0
AMP_ORIGIN = (-36.0, 18.0, 5.5)
MIC_Y = 36.0
MIC_X = -16.5
MIC_ORIGIN = (MIC_X - 7.5, MIC_Y - 7.5, 96.5)
REAR_SCREWS = [(x, z) for x in (-43, 43) for z in (11, 93)]
BRIDGE_SCREW_R = 50.6
COUPONS = {"driver_fit_test_ring", "clamp_test"}


@dataclass(frozen=True)
class Orientation:
    axis: tuple = (1, 0, 0)
    angle: float = 0

    def rotate(self, shape, direction=1):
        return shape.rotate((0, 0, 0), self.axis, direction * self.angle)


def box(x0, x1, y0, y1, z0, z1):
    return cq.Solid.makeBox(x1 - x0, y1 - y0, z1 - z0, cq.Vector(x0, y0, z0))


def block(origin, size):
    x, y, z = origin
    w, l, h = size
    return box(x, x + w, y, y + l, z, z + h)


def cy(x, z, r, y0, y1):
    return cq.Solid.makeCylinder(r, y1 - y0, (x, y0, z), (0, 1, 0))


def cz(x, y, r, z0, z1):
    return cq.Solid.makeCylinder(r, z1 - z0, (x, y, z0))


def ring_y(inner, outer, y0, y1):
    return cy(0, CENTRE, outer, y0, y1).cut(cy(0, CENTRE, inner, y0 - 1, y1 + 1))


def gasket_in_place(compressed):
    width = COMPRESSED_W if compressed else GASKET_W
    height = COMPRESSED_H if compressed else GASKET_H
    bottom = SHOULDER - GROOVE_D
    return ring_y(GROOVE_R - width / 2, GROOVE_R + width / 2, bottom, bottom + height)


def window(x, z, w, h, r, y0, y1):
    return (cq.Workplane("XZ", origin=(x, y1, z)).rect(w, h)
            .extrude(y1 - y0).edges("|Y").fillet(r).val())


def rotate_about_driver(shape, angle):
    return shape.rotate((0, 0, CENTRE), (0, 1, CENTRE), angle)


def radial_slot(angle, r0, r1, width, y0, y1):
    # Annular sector. Radial sides meet the bore cleanly; a rectangular slot
    # left thin cusps where its parallel sides crossed the cylinder.
    import math
    half = math.degrees(math.atan((width / 2) / (CLAMP_ID / 2)))
    reach = r1 + 1.0
    a0 = math.radians(angle - half)
    a1 = math.radians(angle + half)
    points = [
        (0.0, CENTRE),
        (reach * math.cos(a0), CENTRE + reach * math.sin(a0)),
        (reach * math.cos(a1), CENTRE + reach * math.sin(a1)),
    ]
    # XZ workplane coordinates are (x, z). Extrude toward -Y from y1 to y0.
    wedge = (cq.Workplane("XZ", origin=(0, y1, 0))
             .polyline(points).close().extrude(y1 - y0).val())
    return ring_y(r0, r1, y0 - 0.05, y1 + 0.05).intersect(wedge)


def tab_notches(y0, y1, inner):
    return [radial_slot(angle, inner, NOTCH_OUTER, NOTCH_WIDTH, y0, y1)
            for angle in TAB_ANGLES]


def stepped_seat(blank, top):
    lead = cq.Solid.makeCone(OPENING / 2 + 0.6, OPENING / 2, 0.6,
                             (0, FRONT, CENTRE), (0, 1, 0))
    groove = ring_y(GROOVE_R - GROOVE_W / 2, GROOVE_R + GROOVE_W / 2,
                    SHOULDER - GROOVE_D, SHOULDER)
    seat = blank.cut(
        lead,
        cy(0, CENTRE, OPENING / 2, FRONT - 1, top + 1),
        cy(0, CENTRE, SEAT / 2, SHOULDER, top + 0.05),
        groove,
    )
    # Tabs on the driver face stand outside the drum and need a seat relief.
    # Start at the seat shoulder so the notch does not nick the gasket groove.
    return seat.cut(*tab_notches(SHOULDER, top + 0.05, OPENING / 2)).clean()


def rotate_stopper(shape, direction=1):
    return shape.rotate((0, 0, CENTRE), (0, 1, CENTRE), direction * STOPPER_ANGLE)


def stopper_pad(compressed):
    height = PAD_INSTALLED if compressed else PAD_THICKNESS
    return ring_y(MAGNET_VENT / 2, 8, BRIDGE_FACE - height, BRIDGE_FACE)


def front_baffle():
    baffle = stepped_seat(
        box(-53, 53, FRONT, -50, 0, 106).fuse(cy(0, CENTRE, 46, -50.1, SEAT_BACK)),
        SEAT_BACK,
    )
    land = ring_y(41.75, 44, SHOULDER, DRIVER_Y)
    stops = [
        land.intersect(box(-2.5, 2.5, SHOULDER, DRIVER_Y, 9, 15)),
        land.intersect(box(-2.5, 2.5, SHOULDER, DRIVER_Y, 91, 97)),
        land.intersect(box(-44, -38, SHOULDER, DRIVER_Y, 50.5, 55.5)),
        land.intersect(box(38, 44, SHOULDER, DRIVER_Y, 50.5, 55.5)),
    ]
    bosses = [cy(x, z, 4.6, -50.1, EAR_FRONT) for x, z in CLAMP_SCREWS]
    holes = [cy(x, z, INSERT_HOLE / 2, EAR_FRONT - INSERT_DEPTH, EAR_FRONT + 0.1)
             for x, z in CLAMP_SCREWS]
    return baffle.fuse(*stops, *bosses).cut(*holes).clean()


def _ear_gusset(x, z):
    # 45 degree ramp from the collar front up to the ear, so the ear prints
    # without a flat ceiling when the collar front is on the bed.
    dx, dz = x, z - CENTRE
    radius = (dx * dx + dz * dz) ** 0.5
    ux, uz = dx / radius, dz / radius
    rise = EAR_FRONT - CLAMP_FRONT
    inner = CLAMP_ID / 2 + CLAMP_WALL - 0.2
    outer = radius - 4.7  # stay clear of the baffle boss
    width = 7.2
    px, pz = -uz * width / 2, ux * width / 2
    # Profile in the radial/Y plane, extruded across the ear width.
    profile = [
        (inner, CLAMP_FRONT),
        (outer, CLAMP_FRONT),
        (outer, EAR_FRONT),
        (inner + rise, EAR_FRONT),
    ]
    plane = cq.Plane(origin=(ux * 0, 0, CENTRE), xDir=(ux, 0, uz), normal=(-uz, 0, ux))
    return (cq.Workplane(plane).polyline(profile).close().extrude(width)
            .val().translate((-uz * width / 2, 0, ux * width / 2)))


def _ear_web(x, z):
    # Radial web from the collar wall out to the screw ear.
    dx, dz = x, z - CENTRE
    radius = (dx * dx + dz * dz) ** 0.5
    ux, uz = dx / radius, dz / radius
    inner, outer = CLAMP_ID / 2 + CLAMP_WALL - 0.4, radius
    width = 6.0
    px, pz = -uz * width / 2, ux * width / 2
    corners = [
        (ux * inner + px, uz * inner + pz),
        (ux * inner - px, uz * inner - pz),
        (ux * outer - px, uz * outer - pz),
        (ux * outer + px, uz * outer + pz),
    ]
    return (cq.Workplane("XZ", origin=(0, EAR_BACK, 0))
            .polyline([(cx, CENTRE + cz) for cx, cz in corners]).close()
            .extrude(EAR_THICKNESS).val())


def stopper_leg(sign):
    # Straight leg outside the drum. The driver only narrows behind the collar.
    inner, outer = 45.4, 45.4 + LEG_WIDTH
    xs = sorted((sign * inner, sign * outer))
    return box(xs[0], xs[1], CLAMP_BACK - 0.2, BRIDGE_FACE,
               CENTRE - LEG_WIDTH / 2, CENTRE + LEG_WIDTH / 2)


def radial_pad(angle, r0, r1, width, y0, y1):
    # Arc pad: the outer edge stays on radius r1, clear of the chassis wall.
    band = ring_y(r0, r1, y0, y1)
    clip = radial_slot(angle, r0 - 0.2, r1 + 0.2, width, y0 - 0.1, y1 + 0.1)
    return band.intersect(clip)


def collar_reliefs(y0, y1):
    # The 2.4 mm notch is deeper than the 2.5 mm wall, so each notch sits in a
    # local pad. The pad overlaps the ring beside the notch and leaves 1.8 mm.
    pads = [radial_pad(angle, COLLAR_OUTER - 1.2, NOTCH_OUTER + NOTCH_WALL,
                       NOTCH_WIDTH + 3.2, y0, y1)
            for angle in TAB_ANGLES]
    notches = tab_notches(y0 - 0.1, y1 + 0.1, CLAMP_ID / 2 - 0.2)
    return pads, notches


def clamp_ring():
    radius = CLAMP_ID / 2
    band = ring_y(radius, radius + CLAMP_WALL, CLAMP_FRONT, CLAMP_BACK)
    pads, notches = collar_reliefs(CLAMP_FRONT, CLAMP_BACK)
    ears = [cy(x, z, 4.6, EAR_FRONT, EAR_BACK) for x, z in CLAMP_SCREWS]
    webs = [_ear_web(x, z) for x, z in CLAMP_SCREWS]
    holes = [cy(x, z, 1.7, EAR_FRONT - 0.2, EAR_BACK + 0.2) for x, z in CLAMP_SCREWS]
    legs = [rotate_stopper(stopper_leg(sign)) for sign in (-1, 1)]
    pilots = [
        rotate_stopper(cy(sign * BRIDGE_SCREW_R, CENTRE, INSERT_HOLE / 2,
                          BRIDGE_FACE - INSERT_DEPTH, BRIDGE_FACE + 0.1))
        for sign in (-1, 1)
    ]
    return band.fuse(*pads, *ears, *webs, *legs).cut(*notches, *holes, *pilots).clean()


def stopper_bridge():
    base_back = BRIDGE_FACE + BRIDGE_BASE
    beam = box(-BRIDGE_HALF, BRIDGE_HALF, BRIDGE_FACE, base_back, CENTRE - 6.0, CENTRE + 6.0)
    profile = [(-38, base_back - 0.1), (38, base_back - 0.1),
               (30, BRIDGE_FACE + BRIDGE_DEPTH), (-30, BRIDGE_FACE + BRIDGE_DEPTH)]
    rib = (cq.Workplane("XY", origin=(0, 0, CENTRE - 6.0))
           .polyline(profile).close().extrude(12.0).val())
    holes = [cy(sign * BRIDGE_SCREW_R, CENTRE, 1.7, BRIDGE_FACE - 0.2, base_back + 0.2)
             for sign in (-1, 1)]
    vent = cy(0, CENTRE, MAGNET_VENT / 2, BRIDGE_FACE - 1, BRIDGE_FACE + BRIDGE_DEPTH + 1)
    return rotate_stopper(beam.fuse(rib).cut(vent, *holes).clean())


def chassis():
    floor = box(-50, 50, -50, BACK, 0, 3)
    sides = []
    for sign in (-1, 1):
        sides.append(box(*sorted((48 * sign, 50 * sign)), -50, BACK, 0, 102))
        pitch = (BACK + 50 - FIN_WIDTH) / (FIN_COUNT - 1)
        for index in range(FIN_COUNT):
            y = -50 + index * pitch
            sides.append(box(*sorted((49.9 * sign, 53 * sign)), y, y + FIN_WIDTH, 0, 106))
    return floor.fuse(*sides).clean()


def roof():
    lid = box(-49.8, 49.8, -50, BACK, 102, 106)
    return lid.cut(cz(0, 0, 36.3, 104, 107), cz(MIC_X, MIC_Y, 0.75, 101, 107)).clean()


def feedthrough(radius=3, y0=None, y1=None):
    y0 = DIVIDER_Y0 - 1 if y0 is None else y0
    y1 = DIVIDER_Y0 + DIVIDER_WALL + 1 if y1 is None else y1
    t = radius / 2**0.5
    crown = (cq.Workplane("XZ", origin=(0, y1, 0))
             .polyline([(t, 28 - t), (2 * t, 28), (t, 28 + t)]).close()
             .extrude(y1 - y0).val())
    return cy(0, 28, radius, y0, y1).fuse(crown).clean()


def divider():
    x, y, z = ESP_ORIGIN
    slot = box(x - 0.8, x + ESP32[0] + 0.8, DIVIDER_Y0 - 1, DIVIDER_Y0 + DIVIDER_WALL + 1,
               z - 0.8, z + ESP32[2] + 0.8)
    panel = box(-47.8, 47.8, DIVIDER_Y0, DIVIDER_Y0 + DIVIDER_WALL, 3.2, 101.8)
    return panel.cut(feedthrough(), slot).clean()


def rear_rail(x):
    return box(x - 5, x + 5, 42, 50, 6, 98).cut(
        *[cy(x, z, 2, 45, 51) for z in (11, 93)]
    ).clean()


def back_plate():
    plate = box(-47.8, 47.8, 50, BACK, 3.2, 101.8)
    floor = BACK - USB_RECESS_DEPTH
    tools = [
        window(USB_X, USB_Z, *USB_HOLE, 0.7, 49, 54),
        window(USB_X, USB_Z, *USB_RECESS, 1.6, floor, 54),
    ]
    for x, z in REAR_SCREWS:
        tools.extend([
            cy(x, z, 1.7, 49, 54),
            cq.Solid.makeCone(1.7, 3.2, 1.5, (x, 51.5, z), (0, 1, 0)),
        ])
    return plate.cut(*tools).clean()


def esp_sled():
    x, y, z = ESP_ORIGIN
    # Printed on its back face. The board drops in from above before the lid.
    shelf = box(x - 1.6, x + ESP32[0] + 1.6, 32.0, 41.2, z - 2.2, z)
    left = box(x - 1.6, x, 32.0, 41.2, z, z + ESP32[2] + 0.4)
    right = box(x + ESP32[0], x + ESP32[0] + 1.6, 32.0, 41.2, z, z + ESP32[2] + 0.4)
    foot = box(x - 1.6, x + ESP32[0] + 1.6, 32.0, 35.2, 3.0, z)
    return shelf.fuse(left, right, foot).clean()


def amp_pocket():
    x, y, z = AMP_ORIGIN
    base = box(x - 2.4, x + 22.4, y - 2.4, y + 22.4, 3, 12.1)
    return base.cut(box(x - 0.6, x + 20.6, y - 0.6, y + 20.6, z - 0.5, 13)).clean()


def mic_pocket():
    x, y, _ = MIC_ORIGIN
    frame = box(x - 2.4, x + 17.4, y - 2.4, y + 17.4, 95.8, 102)
    return frame.cut(box(x - 0.6, x + 15.6, y - 0.6, y + 15.6, 95, 103)).clean()


def plinth():
    return box(-60, 60, -60, 60, -10, -6).fuse(
        box(-54, 54, -54, 54, -6, -2), box(-37, 37, -36, 36, -2, 0)
    ).clean()


def clamp_test_ring():
    # Three 0.20 mm layers: a quick bore check before the full collar.
    ring = ring_y(CLAMP_ID / 2, CLAMP_ID / 2 + CLAMP_WALL, 0, 0.6)
    pads, notches = collar_reliefs(0, 0.6)
    return ring.fuse(*pads).cut(*notches).clean()


def build_parts():
    front_up = Orientation((1, 0, 0), 90)
    collar = clamp_ring()
    return {
        "chassis": (chassis(), Orientation(), "#777b7d"),
        "front_baffle": (front_baffle(), front_up, "#777b7d"),
        "roof": (roof(), Orientation(), "#777b7d"),
        "divider": (divider(), front_up, "#8a8d8d"),
        "clamp_ring": (collar, front_up, "#262729"),
        "clamp_test": (clamp_test_ring(), front_up, "#262729"),
        "stopper_bridge": (stopper_bridge(), front_up, "#393b3e"),
        "stopper_pad": (stopper_pad(False), front_up, "#222224"),
        "gasket": (gasket_in_place(False), front_up, "#222224"),
        "rear_rail_left": (rear_rail(-43), front_up, "#494b4b"),
        "rear_rail_right": (rear_rail(43), front_up, "#494b4b"),
        "back_plate": (back_plate(), front_up, "#343739"),
        "esp_sled": (esp_sled(), front_up, "#424447"),
        "amp_pocket": (amp_pocket(), Orientation(), "#424447"),
        "mic_pocket": (mic_pocket(), Orientation(), "#424447"),
        "top_disc": (cz(0, 0, 36, 104, 106).cut(cz(MIC_X, MIC_Y, 0.75, 103, 107)),
                     Orientation(), "#ff421c"),
        "plinth": (plinth(), Orientation(), "#1d1e20"),
        "driver_fit_test_ring": (
            stepped_seat(cy(0, CENTRE, 49, FRONT, SEAT_BACK), SEAT_BACK),
            front_up, "#acaaa4"),
    }


def driver_gauge(rotation=-TAB_CLOCK):
    taper = cq.Solid.makeCone(
        DRIVER_FRAME / 2, MAGNET_DIA / 2, DRIVER_DEPTH - DRUM_DEPTH,
        (0, DRUM_END, CENTRE), (0, 1, 0))
    drum = cy(0, CENTRE, DRIVER_FRAME / 2, DRIVER_Y, DRUM_END).fuse(taper)
    # Tabs are built at the measured photo angles, then rotated into the notches.
    # CadQuery's +Y turn carries +X toward -Z, so the installed pose is -TAB_CLOCK.
    tabs = [radial_slot(angle, DRIVER_FRAME / 2 - 1.0, DRIVER_FRAME / 2 + TAB_STICKOUT,
                        TAB_WIDTH, DRIVER_Y, DRIVER_Y + 1.2)
            for angle in TAB_MEASURED]
    gauge = drum.fuse(*tabs).clean()
    if rotation:
        gauge = rotate_about_driver(gauge, rotation)
    return gauge


def bridge_screw_axes():
    # Same rotation as rotate_stopper: +X toward +Z for a positive angle.
    # rotate_stopper uses CadQuery's +Y turn, which carries +X toward -Z.
    angle = STOPPER_ANGLE * 3.141592653589793 / 180.0
    cosine, sine = __import__("math").cos(angle), __import__("math").sin(angle)
    axes = []
    for sign in (-1, 1):
        x = sign * BRIDGE_SCREW_R
        axes.append((x * cosine, CENTRE - x * sine))
    return axes


def esp_gauge():
    # Overall 56 mm envelope. The USB-C shell is narrower than the PCB and is
    # the only part that enters the back-plate opening.
    x, y, z = ESP_ORIGIN
    pcb = block((x, y, z), (ESP32[0], ESP32[1] - USB_CONNECTOR[1], ESP32[2]))
    cx = USB_X - USB_CONNECTOR[0] / 2
    cz = USB_Z - USB_CONNECTOR[2] / 2
    usb = block((cx, ESP_USB_Y - USB_CONNECTOR[1], cz), USB_CONNECTOR)
    return pcb.fuse(usb).clean()


def assembly_parts(parts):
    installed = {name: solid for name, solid in parts.items() if name not in COUPONS}
    installed.update(gasket=gasket_in_place(True), stopper_pad=stopper_pad(True))
    return installed


def export():
    from verify import verify
    OUT.mkdir(exist_ok=True)
    parts = build_parts()
    offsets = {}
    for name, (shape, orientation, _) in parts.items():
        rotated = orientation.rotate(shape)
        bounds = rotated.BoundingBox()
        offset = (-(bounds.xmin + bounds.xmax) / 2, -(bounds.ymin + bounds.ymax) / 2, -bounds.zmin)
        offsets[name] = offset
        bed = rotated.translate(offset)
        cq.exporters.export(bed, str(OUT / f"{name}.step"))
        bed.exportStl(str(OUT / f"{name}.stl"), tolerance=0.012, angularTolerance=0.08)
    imported = verify(parts, offsets)
    assembly = cq.Assembly(name="HOMEos Mini")
    for name, shape in assembly_parts(imported).items():
        assembly.add(shape, name=name, color=cq.Color(parts[name][2]))
    assembly.save(str(OUT / "assembly.step"))
    return parts, imported


if __name__ == "__main__":
    export()
