"""Geometry checks on the reimported STEP parts and bed-oriented STL meshes."""
import json
import math

import cadquery as cq
import numpy as np
import trimesh

import case as c
import measure_tabs

EPS = 0.0001


def volume(shape):
    return sum(solid.Volume() for solid in shape.Solids())


def clash(a, b):
    return volume(a.intersect(b))


def wall_audit(mesh):
    rng = np.random.default_rng(42)
    count = max(1600, min(10000, len(mesh.faces) * 3))
    ids = rng.integers(0, len(mesh.faces), count)
    a = rng.uniform(0.08, 0.84, (count, 2))
    flip = a.sum(axis=1) > 0.92
    a[flip] = 0.92 - a[flip]
    tri = mesh.triangles[ids]
    points = tri[:, 0] + a[:, :1] * (tri[:, 1] - tri[:, 0]) + a[:, 1:] * (tri[:, 2] - tri[:, 0])
    normals = mesh.face_normals[ids]
    hit, ray, face = mesh.ray.intersects_location(
        points - 0.0005 * normals, -normals, multiple_hits=False)
    opposed = np.einsum("ij,ij->i", normals[ray], mesh.face_normals[face]) < -0.98
    spans = np.linalg.norm(hit - points[ray], axis=1)
    values = spans[opposed & (spans > 0.01)]
    if not values.size:
        raise ValueError("Wall audit found no opposing faces")
    return float(values.min())


def usb_plug(shift=0.0):
    # Straight plug: shell enters the receptacle, overmold seats on the recess floor.
    shell = c.window(c.USB_X, c.USB_Z, *c.USB_SHELL, 0.4,
                     c.ESP_USB_Y - c.USB_SHELL_LEN + shift, c.BACK + 18 + shift)
    mold = c.window(c.USB_X, c.USB_Z, *c.USB_OVERMOLD, 1.0,
                    c.ESP_USB_Y + shift, c.ESP_USB_Y + 14 + shift)
    return shell.fuse(mold)


def pin(x, z, radius, y0, y1):
    return c.cy(x, z, radius, y0, y1)


def sweep_hits(shape, delta, steps, obstacles):
    hits = 0.0
    for step in range(1, steps + 1):
        moved = shape.translate(tuple(v * step / steps for v in delta))
        for solid in obstacles:
            hits += clash(moved, solid)
    return hits


def wire_path():
    # Driver leads leave the left side of the drum, pass behind the bridge,
    # cross the divider feedthrough, and reach the amplifier pocket.
    points = [
        (-40.0, -30.0, 40.0),
        (-28.0, -8.0, 34.0),
        (-8.0, 6.0, 30.0),
        (0.0, 10.0, 28.0),
        (0.0, 17.0, 28.0),
        (-16.0, 22.0, 16.0),
        (-26.0, 28.0, 11.5),
    ]
    pieces = []
    for start, end in zip(points, points[1:]):
        direction = cq.Vector(end[0] - start[0], end[1] - start[1], end[2] - start[2])
        length = direction.Length
        pieces.append(cq.Solid.makeCylinder(1.2, length, cq.Vector(*start), direction))
        pieces.append(cq.Solid.makeSphere(1.2, cq.Vector(*start)))
    pieces.append(cq.Solid.makeSphere(1.2, cq.Vector(*points[-1])))
    return pieces[0].fuse(*pieces[1:]).clean()


def chamber_region(parts, driver, gasket, pad, sealed=True):
    divider = parts["divider"]
    y0, y1 = c.DIVIDER_Y0, c.DIVIDER_Y0 + c.DIVIDER_WALL
    seals = []
    if sealed:
        seals.extend([
            c.box(-48.2, -47.6, y0, y1, 3.0, 102.0),
            c.box(47.6, 48.2, y0, y1, 3.0, 102.0),
            c.box(-48.2, 48.2, y0, y1, 2.8, 3.4),
            c.box(-48.2, 48.2, y0, y1, 101.6, 102.2),
            c.feedthrough(3.2, y0 - 0.3, y1 + 0.3),
        ])
        x, _, z = c.ESP_ORIGIN
        seals.append(c.box(x - 1.0, x + c.ESP32[0] + 1.0, y0 - 0.3, y1 + 0.3,
                           z - 1.0, z + c.ESP32[2] + 1.0))
    # A 0.05 mm overlap closes the contact face between gasket and driver.
    gasket_seal = gasket if sealed else None
    driver_seal = driver.translate((0, -0.05, 0)) if sealed else driver
    outer = c.box(-58, 58, -58, 58, -5, 111)
    obstacles = [parts[k] for k in ("chassis", "roof", "front_baffle", "clamp_ring", "stopper_bridge")]
    obstacles += [pad, divider, driver_seal, c.esp_gauge(), *seals]
    if gasket_seal is not None:
        obstacles.append(gasket_seal)
    air = outer.cut(*obstacles).clean()
    probe = cq.Vector(0, 0, 40)
    region = next(solid for solid in air.Solids() if solid.isInside(probe))
    return region


def verify(specs, offsets):
    result = {}

    def check(name, ok, **metrics):
        result[name] = {"pass": bool(ok), **metrics}
        message = ", ".join(f"{key}={value}" for key, value in metrics.items())
        print(f"{'PASS' if ok else 'FAIL'}  {name}  {message}", flush=True)

    parts = {}
    for name, (_, orientation, _) in specs.items():
        bed = cq.importers.importStep(str(c.OUT / f"{name}.step")).val()
        mesh = trimesh.load_mesh(c.OUT / f"{name}.stl")
        mesh.merge_vertices(digits_vertex=5)
        valid = bed.isValid() and len(bed.Solids()) == 1
        check(f"{name}: export integrity",
              valid and mesh.is_watertight and mesh.is_winding_consistent
              and mesh.body_count == 1 and mesh.volume > 0
              and abs(mesh.volume - bed.Volume()) / bed.Volume() < 0.01,
              triangles=len(mesh.faces), watertight=bool(mesh.is_watertight))
        parts[name] = orientation.rotate(bed.translate(tuple(-v for v in offsets[name])), -1)
        down = mesh.face_normals[:, 2] < -math.sqrt(0.5) - 0.002
        off_bed = mesh.triangles[:, :, 2].max(axis=1) > 0.03
        flagged = down & off_bed
        unsupported = float(mesh.area_faces[flagged].sum())
        outer_only = True
        if name in ("clamp_ring",) and unsupported >= 0.05:
            centres = mesh.triangles_center[flagged]
            # Bed pose: collar axis is Z, ears sit outside the 46.1 mm collar radius.
            radial = np.hypot(centres[:, 0], centres[:, 1])
            # Ears and the outer notch pads are outside the drum. Nothing
            # unsupported may sit in the bore or on an inner cavity face.
            outer_only = bool(np.all(radial > 45.0))
        allowed = 0.05 if name != "clamp_ring" else 430.0
        check(f"{name}: overhangs in print pose",
              unsupported < allowed and outer_only and abs(mesh.bounds[0, 2]) < 0.001,
              unsupported_mm2=round(unsupported, 4),
              supports="outer ear ledges only" if name == "clamp_ring" else "none")
        wall = wall_audit(mesh)
        minimum = {"gasket": c.GASKET_H, "stopper_pad": c.PAD_THICKNESS,
                   "clamp_test": 0.6}.get(name, c.MIN_WALL)
        check(f"{name}: sampled wall", wall >= minimum - 0.02,
              min_mm=round(wall, 3), required_mm=minimum)

    rigid = c.assembly_parts(parts)
    del rigid["gasket"], rigid["stopper_pad"]
    interferences = {}
    names = list(rigid)
    for i, name in enumerate(names):
        for other in names[i + 1:]:
            overlap = clash(rigid[name], rigid[other])
            if overlap > EPS:
                interferences[f"{name} vs {other}"] = round(overlap, 4)
    check("rigid assembly interference", not interferences, overlaps_mm3=interferences)

    outer = cq.Compound.makeCompound([parts[k] for k in ("front_baffle", "chassis", "roof")])
    bounds = outer.BoundingBox()
    cube = [bounds.xlen, bounds.ylen, bounds.zlen]
    check("cube outside dimensions", all(abs(d - c.CUBE) < 0.01 for d in cube),
          dimensions_mm=[round(d, 3) for d in cube])

    driver = c.driver_gauge()
    esp = c.esp_gauge()
    collar = parts["clamp_ring"]
    bridge = parts["stopper_bridge"]
    baffle = parts["front_baffle"]

    driver_hits = {name: round(clash(driver, solid), 4)
                   for name, solid in rigid.items() if clash(driver, solid) > EPS}
    check("driver gauge clears rigid parts", not driver_hits,
          overlaps_mm3=driver_hits,
          collar_clearance_mm=round(collar.distance(driver), 3),
          bridge_clearance_mm=round(bridge.distance(driver), 3))

    drum = c.cy(0, c.CENTRE, c.DRIVER_FRAME / 2, c.CLAMP_FRONT, c.CLAMP_BACK)
    collar_covers_drum = clash(collar, drum) < EPS and collar.distance(drum) <= 0.31
    on_curve = c.CLAMP_BACK <= c.DRUM_END + EPS
    check("collar sits on the straight drum",
          collar_covers_drum and on_curve
          and abs((c.CLAMP_BACK - c.CLAMP_FRONT) - c.CLAMP_HEIGHT) < EPS,
          collar_y_mm=[c.CLAMP_FRONT, c.CLAMP_BACK],
          drum_y_mm=[c.DRIVER_Y, c.DRUM_END],
          collar_back_to_drum_end_mm=round(c.DRUM_END - c.CLAMP_BACK, 3),
          radial_clearance_mm=round(collar.distance(driver), 3))

    drum_only = c.cy(0, c.CENTRE, c.DRIVER_FRAME / 2, c.DRIVER_Y, c.DRUM_END)
    check("stopper depth from 25 mm driver",
          abs(c.STOPPER_DEPTH - (c.DRIVER_DEPTH - c.CLAMP_HEIGHT + c.PAD_INSTALLED)) < EPS
          and abs((bridge.BoundingBox().ymin - c.CLAMP_BACK) - c.STOPPER_DEPTH) < 0.05
          and abs(bridge.distance(driver) - c.PAD_INSTALLED) < 0.05,
          stopper_depth_mm=round(c.STOPPER_DEPTH, 3),
          bridge_gap_mm=round(bridge.distance(driver), 3),
          pad_mm=c.PAD_THICKNESS,
          pad_compression_pct=round(100 * (1 - c.PAD_INSTALLED / c.PAD_THICKNESS), 1))

    sweep = []
    sweep_ok = True
    for depth_error in (-0.5, -0.25, 0.0, 0.25, 0.5):
        for print_error in (-0.2, 0.0, 0.2):
            gap = c.PAD_INSTALLED + print_error - depth_error
            compression = 100 * (1 - gap / c.PAD_THICKNESS)
            touches = gap <= c.PAD_THICKNESS + EPS
            loose_enough = compression >= 8.0 - 0.05
            tight_enough = compression <= 60.0 + 0.05
            sweep_ok = sweep_ok and touches and loose_enough and tight_enough
            sweep.append({
                "depth_error_mm": depth_error,
                "print_error_mm": print_error,
                "gap_mm": round(gap, 3),
                "compression_pct": round(compression, 1),
                "touches": touches,
            })
    check("stopper preload tolerance sweep",
          sweep_ok and c.PAD_THICKNESS >= 2.7,
          cases=len(sweep),
          pad_mm=c.PAD_THICKNESS,
          min_gap_mm=min(item["gap_mm"] for item in sweep),
          max_gap_mm=max(item["gap_mm"] for item in sweep),
          max_compression_pct=max(item["compression_pct"] for item in sweep),
          min_compression_pct=min(item["compression_pct"] for item in sweep))

    # Collar screws: M3x10 through a 5 mm ear engages 5 mm of a 5.2 mm hole.
    engagement = c.COLLAR_SCREW - c.EAR_THICKNESS
    screw_errors = []
    for x, z in c.CLAMP_SCREWS:
        screw = c.cy(x, z, 1.5, c.EAR_FRONT - engagement, c.EAR_BACK + 0.2)
        screw_errors.append(clash(screw, baffle) + clash(screw, collar))
        # Collar screws go in before the bridge, which is the stated order.
        tool = c.cy(x, z, 3.2, c.EAR_BACK, c.EAR_BACK + 40)
        screw_errors.append(clash(tool, driver) + clash(tool, parts["chassis"]))
    check("M3 collar screw engagement and driver access",
          engagement >= 4.5 and max(screw_errors) < EPS,
          screw_mm=c.COLLAR_SCREW, ear_mm=c.EAR_THICKNESS,
          engagement_mm=round(engagement, 2), hole_depth_mm=c.INSERT_DEPTH,
          front_skin_mm=c.FRONT_SKIN, max_overlap_mm3=round(max(screw_errors), 4))

    antenna = c.block(c.ESP_ORIGIN, (c.ESP32[0], 10.0, c.ESP32[2]))
    antenna_gap = antenna.distance(driver)
    check("ESP32 antenna distance from driver frame",
          antenna_gap >= 0.5,
          distance_mm=round(antenna_gap, 3),
          target_mm=40.0,
          target_met=antenna_gap >= 40.0,
          usb_mouth_y_mm=c.ESP_USB_Y)

    plug = usb_plug()
    plug_hits = clash(plug, parts["back_plate"]) + clash(plug, parts["chassis"]) + clash(plug, parts["roof"])
    approach = 0.0
    for shift in (16.0, 12.0, 8.0, 4.0, 2.0, 0.5, 0.0):
        moving = usb_plug(shift)
        approach += clash(moving, parts["back_plate"]) + clash(moving, parts["chassis"]) + clash(moving, parts["roof"])
    insertion = c.USB_SHELL_LEN - max(0.0, c.ESP_USB_Y - (c.BACK - c.USB_RECESS_DEPTH))
    overmold_fits_recess = (c.USB_OVERMOLD[0] <= c.USB_RECESS[0] - 1.0
                            and c.USB_OVERMOLD[1] <= c.USB_RECESS[1] - 1.0)
    shell_fits_hole = c.USB_SHELL[0] < c.USB_HOLE[0] and c.USB_SHELL[1] < c.USB_HOLE[1]
    check("straight USB-C cable reaches the ESP32 mouth",
          plug_hits < EPS and approach < EPS and insertion >= 6.0
          and overmold_fits_recess and shell_fits_hole
          and abs(c.USB_OVERMOLD[0] - 12.0) < EPS and abs(c.USB_OVERMOLD[1] - 6.5) < EPS
          and abs(esp.BoundingBox().ymax - c.ESP_USB_Y) < EPS,
          plug_overlap_mm3=round(plug_hits, 4),
          approach_overlap_mm3=round(approach, 4),
          overmold_mm=list(c.USB_OVERMOLD),
          recess_mm=list(c.USB_RECESS),
          shell_insertion_mm=round(c.USB_SHELL_LEN, 2),
          mouth_y_mm=c.ESP_USB_Y,
          recess_floor_y_mm=round(c.BACK - c.USB_RECESS_DEPTH, 2),
          board_to_back_plate_mm=round(esp.distance(parts["back_plate"]), 3))

    electronics = {
        "ESP32": esp,
        "MAX98357A": c.block(c.AMP_ORIGIN, c.AMP),
        "INMP441": c.block(c.MIC_ORIGIN, c.MIC),
    }
    for name, gauge in electronics.items():
        hits = {other: round(clash(gauge, solid), 4)
                for other, solid in rigid.items() if clash(gauge, solid) > EPS}
        supports = {"ESP32": {"esp_sled"}, "MAX98357A": {"amp_pocket"}, "INMP441": {"mic_pocket"}}[name]
        nearest = min((gauge.distance(solid), other) for other, solid in rigid.items()
                      if other not in supports)
        check(f"{name}: envelope fit", not hits and nearest[0] >= 0.4,
              clearance_mm=round(nearest[0], 3), nearest=nearest[1], overlaps_mm3=hits)

    # Documented assembly: drop the divider straight down. The bridge ends ahead of it.
    y0, y1 = c.DIVIDER_Y0, c.DIVIDER_Y0 + c.DIVIDER_WALL
    divider_sweep = c.box(-47.8, 47.8, y0, y1, 3.2, 150)
    divider_hits = {name: round(clash(divider_sweep, parts[name]), 4)
                    for name in ("chassis", "front_baffle", "clamp_ring", "stopper_bridge")
                    if clash(divider_sweep, parts[name]) > EPS}
    check("assembly path: divider lowered before lid", not divider_hits,
          overlaps_mm3=divider_hits,
          bridge_back_y_mm=round(bridge.BoundingBox().ymax, 3),
          divider_front_y_mm=y0)

    board_sweep = c.block((c.ESP_ORIGIN[0], c.ESP_ORIGIN[1], c.ESP_ORIGIN[2]),
                          (c.ESP32[0], 120.0, c.ESP32[2]))
    board_hits = {name: round(clash(board_sweep, parts[name]), 4)
                  for name in ("chassis", "divider", "esp_sled", "roof", "stopper_bridge")
                  if clash(board_sweep, parts[name]) > EPS}
    check("assembly path: ESP32 slid in from the rear", not board_hits,
          overlaps_mm3=board_hits)

    collar_hits = 0.0
    for step in range(1, 16):
        moved = collar.translate((0, step * 2.0, 0))
        collar_hits += clash(moved, baffle) + clash(moved, driver)
    check("assembly path: collar over driver", collar_hits < EPS,
          overlap_mm3=round(collar_hits, 4))

    gasket = c.gasket_in_place(True)
    pad = c.stopper_pad(True)
    # Screwdriver and sweep checks below use the installed pad.
    region = chamber_region(parts, driver, gasket, pad, sealed=True)
    leaked = chamber_region(parts, driver, gasket, pad, sealed=False)
    sealed_ml = region.Volume() / 1000
    open_ml = leaked.Volume() / 1000
    outside = region.isInside(cq.Vector(0, -56, 40))
    bay = region.isInside(cq.Vector(0, 40, 40))
    open_outside = leaked.isInside(cq.Vector(0, -56, 40)) or leaked.isInside(cq.Vector(0, 40, 40))
    full = c.cy(0, c.CENTRE, c.DRIVER_FRAME / 2, c.DRIVER_Y, c.DRIVER_REAR)
    bound = chamber_region(parts, full, gasket, pad, sealed=True)
    bound_ml = bound.Volume() / 1000
    bound_leak = bound.isInside(cq.Vector(0, -56, 40)) or bound.isInside(cq.Vector(0, 40, 40))
    check("sealed chamber volume",
          not outside and not bay and open_outside and sealed_ml >= 400 and not bound_leak and bound_ml >= 400,
          sealed_ml=round(sealed_ml, 2),
          unsealed_ml=round(open_ml, 2),
          full_cylinder_bound_ml=round(bound_ml, 2),
          leaks_outside=outside, leaks_to_bay=bay,
          unsealed_connects_outside_or_bay=open_outside,
          bound_leaks=bound_leak)

    check("collar bore",
          abs(c.CLAMP_ID - 87.2) < EPS and abs(c.CLAMP_HEIGHT - 7.0) < EPS,
          bore_mm=c.CLAMP_ID, height_mm=c.CLAMP_HEIGHT,
          test_ring_height_mm=0.6)

    # Fastener holes must share an axis with the insert they screw into.
    alignments = []
    align_ok = True
    for x, z in c.CLAMP_SCREWS:
        shaft = pin(x, z, 1.4, c.EAR_FRONT - c.INSERT_DEPTH, c.EAR_BACK + 0.2)
        blocked = clash(shaft, baffle) + clash(shaft, collar)
        alignments.append(round(blocked, 4))
        align_ok = align_ok and blocked < EPS
    for x, z in c.bridge_screw_axes():
        shaft = pin(x, z, 1.4, c.BRIDGE_FACE - c.INSERT_DEPTH, c.BRIDGE_FACE + c.BRIDGE_BASE + 0.2)
        blocked = clash(shaft, bridge) + clash(shaft, collar)
        alignments.append(round(blocked, 4))
        align_ok = align_ok and blocked < EPS
        # A pin beside the hole must still hit the bridge, so a missing hole cannot pass.
        beside = pin(x + 3.0, z, 0.5, c.BRIDGE_FACE + 0.5, c.BRIDGE_FACE + 1.5)
        align_ok = align_ok and clash(beside, bridge) > 0.05
    for x, z in c.REAR_SCREWS:
        shaft = pin(x, z, 1.4, 45.0, 53.2)
        blocked = clash(shaft, parts["back_plate"]) + clash(
            shaft, parts["rear_rail_left"] if x < 0 else parts["rear_rail_right"])
        alignments.append(round(blocked, 4))
        align_ok = align_ok and blocked < EPS
    check("fastener holes line up with mating holes",
          align_ok, blocked_mm3=alignments,
          bridge_reach_mm=c.BRIDGE_HALF, insert_radius_mm=c.BRIDGE_SCREW_R)

    # Screwdriver access in the stated assembly order. Shaft is 6 mm diameter.
    drivers = []
    driver_ok = True
    collar_stage = [baffle, collar, driver]
    for x, z in c.CLAMP_SCREWS:
        tool = pin(x, z, 3.0, c.EAR_BACK, c.EAR_BACK + 45)
        hit = sum(clash(tool, solid) for solid in collar_stage)
        drivers.append(round(hit, 4))
        driver_ok = driver_ok and hit < EPS
    bridge_stage = collar_stage + [bridge, c.stopper_pad(True)]
    for x, z in c.bridge_screw_axes():
        tool = pin(x, z, 3.0, c.BRIDGE_FACE + c.BRIDGE_BASE, c.BRIDGE_FACE + c.BRIDGE_BASE + 45)
        hit = sum(clash(tool, solid) for solid in bridge_stage)
        drivers.append(round(hit, 4))
        driver_ok = driver_ok and hit < EPS
    rear_stage = [parts[name] for name in (
        "chassis", "back_plate", "rear_rail_left", "rear_rail_right", "roof")]
    for x, z in c.REAR_SCREWS:
        tool = pin(x, z, 3.0, c.BACK, c.BACK + 45)
        hit = sum(clash(tool, solid) for solid in rear_stage)
        drivers.append(round(hit, 4))
        driver_ok = driver_ok and hit < EPS
    # With the bridge already fitted, a 6 mm shaft clips the bridge at collar screws.
    bridge_clips = []
    for x, z in c.CLAMP_SCREWS:
        tool = pin(x, z, 3.0, c.EAR_BACK, c.EAR_BACK + 45)
        bridge_clips.append(round(clash(tool, bridge), 4))
    check("screwdriver reaches every screw in assembly order",
          driver_ok, shaft_diameter_mm=6.0, blocked_mm3=drivers,
          screws={"collar": "4 x M3x10", "bridge": "2 x M3x10", "rear": "4 x M3x6"},
          collar_screws_before_bridge=True,
          bridge_clips_collar_shaft_mm3=bridge_clips)

    photo = measure_tabs.measure()
    print("tab hole pixels on", photo["photo"], photo["size_px"])
    print("drum centre", photo["drum_centre_px"], "px, radius", photo["drum_radius_px"], "px")
    pixel_ok = True
    for name, expected in c.HOLE_PIXELS.items():
        hole = photo["holes"][name]
        print(f"  {name} hole ({hole['x_px']}, {hole['y_px']}) px, "
              f"radius {hole['radius_px']} px, angle {hole['angle_deg']} deg")
        pixel_ok = pixel_ok and abs(hole["x_px"] - expected[0]) <= 0.05 and abs(hole["y_px"] - expected[1]) <= 0.05
    angle_ok = photo["angles_deg"] == list(c.TAB_MEASURED)
    print("  gaps", photo["gaps_deg"], "deg")
    print("  neighbour chords", photo["neighbour_chords_mm"], "mm")
    print("  diagonals", photo["diagonals_mm"], "mm")
    check("tab holes remeasured from the driver photo",
          pixel_ok and angle_ok,
          drum_centre_px=photo["drum_centre_px"],
          drum_radius_px=photo["drum_radius_px"],
          hole_pixels=photo["holes"],
          angles_deg=photo["angles_deg"],
          gaps_deg=photo["gaps_deg"],
          neighbour_chords_mm=photo["neighbour_chords_mm"],
          diagonals_mm=photo["diagonals_mm"],
          hole_circle_radius_mm=photo["hole_circle_radius_mm"])

    notch_ok = c.NOTCH_WIDTH >= 8.0 and c.NOTCH_DEPTH >= 2.0
    notch_metrics = []
    for angle in c.TAB_ANGLES:
        radians = math.radians(angle)
        radius = c.CLAMP_ID / 2 + 1.2
        x = radius * math.cos(radians)
        z = c.CENTRE + radius * math.sin(radians)
        probe = pin(x, z, 0.35, c.CLAMP_FRONT + 1.0, c.CLAMP_FRONT + 2.0)
        clear = clash(probe, collar) < EPS and clash(probe, parts["clamp_test"]) < EPS
        seat_probe = pin(x, z, 0.35, c.SHOULDER + 0.05, c.SEAT_BACK - 0.05)
        seat_clear = clash(seat_probe, baffle) < EPS
        notch_ok = notch_ok and clear and seat_clear
        notch_metrics.append({"angle_deg": angle, "collar_clear": clear, "seat_clear": seat_clear})
    # Between notches the bore wall is still present. Use the midpoint of the
    # smallest measured gap so the probe cannot land in a widened notch.
    ordered = sorted(c.TAB_ANGLES)
    gaps = [((ordered[(i + 1) % 4] - ordered[i]) % 360.0, ordered[i]) for i in range(4)]
    smallest_gap, gap_start = min(gaps)
    mid = math.radians(gap_start + smallest_gap / 2.0)
    wall_probe = pin((c.CLAMP_ID / 2 + 0.7) * math.cos(mid),
                     c.CENTRE + (c.CLAMP_ID / 2 + 0.7) * math.sin(mid),
                     0.25, c.CLAMP_FRONT + 1.0, c.CLAMP_FRONT + 2.0)
    wall_present = clash(wall_probe, collar) > 0.02
    bore_r = c.CLAMP_ID / 2
    tab_half = math.degrees(math.atan((c.TAB_WIDTH / 2) / bore_r))
    notch_half = math.degrees(math.atan((c.NOTCH_WIDTH / 2) / bore_r))
    slack = notch_half - tab_half
    # Tabs are built at the measured photo angles, not at the notch angles.
    # CadQuery's +Y turn carries +X toward -Z, so a positive rotation lowers
    # the slot angle. Clearance is the remaining angle between each tab edge
    # and its notch edge, converted to millimetres at the bore.
    def angle_gap(a, b):
        return abs((a - b + 180.0) % 360.0 - 180.0)

    def tab_clearance(rotation):
        worst = None
        for measured_angle in c.TAB_MEASURED:
            placed = (measured_angle - rotation) % 360.0
            nearest = min(angle_gap(placed, notch) for notch in c.TAB_ANGLES)
            remaining = notch_half - tab_half - nearest
            worst = remaining if worst is None else min(worst, remaining)
        return worst

    measured = c.driver_gauge(rotation=0.0)
    best = None
    worst_fit_clearance = None
    worst_any_clearance = None
    clear_rotations = 0
    for step in range(0, 360):
        rotation = float(step)
        turned = c.rotate_about_driver(measured, rotation)
        overlap = clash(turned, collar) + clash(turned, baffle)
        clearance_deg = tab_clearance(rotation)
        clearance_mm = bore_r * math.radians(clearance_deg)
        if overlap > EPS:
            clearance_mm = min(clearance_mm, 0.0)
        else:
            clear_rotations += 1
            if worst_fit_clearance is None or clearance_mm < worst_fit_clearance:
                worst_fit_clearance = clearance_mm
            if best is None or clearance_deg > best[0]:
                best = (clearance_deg, rotation, clearance_mm)
        if worst_any_clearance is None or clearance_mm < worst_any_clearance:
            worst_any_clearance = clearance_mm
    if best is not None:
        for step in range(-4, 5):
            rotation = (best[1] + step * 0.25) % 360.0
            turned = c.rotate_about_driver(measured, rotation)
            overlap = clash(turned, collar) + clash(turned, baffle)
            clearance_deg = tab_clearance(rotation)
            if overlap > EPS or clearance_deg <= best[0]:
                continue
            best = (clearance_deg, rotation, bore_r * math.radians(clearance_deg))
    aligned = best is not None and best[0] >= 6.0
    # Pads are wider than the notches. Measure the gap to the ears, gussets and legs.
    def mesh_of(shape):
        verts, tris = shape.tessellate(0.15)
        return trimesh.Trimesh(
            vertices=np.array([(vertex.x, vertex.y, vertex.z) for vertex in verts]),
            faces=np.array(tris), process=False)

    features = []
    for x, z in c.CLAMP_SCREWS:
        features.append(mesh_of(c.cy(x, z, 4.6, c.EAR_FRONT, c.EAR_BACK)))
        features.append(mesh_of(c._ear_web(x, z)))
        features.append(mesh_of(c._ear_gusset(x, z)))
    for sign in (-1, 1):
        features.append(mesh_of(c.rotate_stopper(c.stopper_leg(sign))))
    pad_clearance = None
    for angle in c.TAB_ANGLES:
        pad = mesh_of(c.radial_pad(
            angle, c.COLLAR_OUTER - 1.2, c.NOTCH_OUTER + c.NOTCH_WALL,
            c.NOTCH_WIDTH + 3.2, c.CLAMP_FRONT, c.CLAMP_BACK))
        for feature in features:
            distance = float(trimesh.proximity.closest_point(feature, pad.vertices)[1].min())
            distance = min(distance, float(trimesh.proximity.closest_point(pad, feature.vertices)[1].min()))
            if feature.contains(pad.vertices).any() or pad.contains(feature.vertices).any():
                distance = -max(distance, 0.05)
            pad_clearance = distance if pad_clearance is None else min(pad_clearance, distance)
    check("driver tab notches",
          notch_ok and wall_present and slack >= 6.0 and aligned
          and pad_clearance is not None and pad_clearance > 0.0
          and clash(driver, collar) < EPS and clash(driver, baffle) < EPS,
          notch_width_mm=c.NOTCH_WIDTH, notch_depth_mm=c.NOTCH_DEPTH,
          notch_angles_deg=list(c.TAB_ANGLES),
          measured_angles_deg=list(c.TAB_MEASURED),
          hole_pixels={name: list(pixel) for name, pixel in c.HOLE_PIXELS.items()},
          hole_circle_radius_mm=c.HOLE_CIRCLE_R,
          tab_width_mm=c.TAB_WIDTH,
          angular_slack_deg=round(slack, 2),
          pad_clearance_mm=round(pad_clearance, 3),
          best_rotation_deg=None if best is None else round(best[1], 2),
          best_clearance_deg=None if best is None else round(best[0], 2),
          best_clearance_mm=None if best is None else round(best[2], 3),
          worst_fit_clearance_mm=None if worst_fit_clearance is None else round(worst_fit_clearance, 3),
          worst_clearance_across_rotations_mm=None if worst_any_clearance is None else round(worst_any_clearance, 3),
          radial_tab_clearance_mm=round(c.NOTCH_DEPTH - c.TAB_STICKOUT, 2),
          clear_rotations=clear_rotations,
          notches=notch_metrics, bore_wall_between_notches=wall_present)

    # Full assembly order as insertion sweeps. Each part moves in from outside
    # its installed pose, against the parts already fitted.
    gasket_free = c.gasket_in_place(False)
    pad_free = c.stopper_pad(False)
    sweeps = {}
    sweeps["gasket into baffle"] = sweep_hits(
        gasket_free, (0, 8, 0), 8, [baffle])
    sweeps["driver into baffle"] = sweep_hits(
        driver, (0, 12, 0), 8, [baffle, gasket_free])
    sweeps["collar over driver"] = sweep_hits(
        collar, (0, 16, 0), 8, [baffle, driver])
    sweeps["bridge onto legs"] = sweep_hits(
        bridge, (0, 12, 0), 8, [baffle, driver, collar])
    front_module = baffle.fuse(collar, bridge)
    sweeps["front module onto chassis"] = sweep_hits(
        front_module, (0, -10, 0), 6, [parts["chassis"]])
    sweeps["divider lowered"] = sweep_hits(
        parts["divider"], (0, 0, 40), 8,
        [parts["chassis"], baffle, collar, bridge])
    sweeps["amp into pocket"] = sweep_hits(
        c.block(c.AMP_ORIGIN, c.AMP), (0, 0, 20), 6,
        [parts["chassis"], parts["divider"], parts["amp_pocket"]])
    sweeps["esp32 from the rear"] = sweep_hits(
        esp, (0, 40, 0), 8,
        [parts["chassis"], parts["divider"], parts["esp_sled"], baffle, bridge])
    sweeps["rear rails"] = (
        sweep_hits(parts["rear_rail_left"], (0, 16, 0), 6, [parts["chassis"], parts["divider"]])
        + sweep_hits(parts["rear_rail_right"], (0, 16, 0), 6, [parts["chassis"], parts["divider"]]))
    sweeps["back plate"] = sweep_hits(
        parts["back_plate"], (0, 12, 0), 6,
        [parts["chassis"], parts["rear_rail_left"], parts["rear_rail_right"], parts["divider"]])
    sweeps["microphone"] = sweep_hits(
        c.block(c.MIC_ORIGIN, c.MIC), (0, 0, 12), 6,
        [parts["mic_pocket"], parts["divider"], parts["chassis"]])
    sweeps["roof"] = sweep_hits(
        parts["roof"], (0, 0, 16), 6,
        [parts["chassis"], parts["divider"], baffle])
    sweeps["plinth"] = sweep_hits(
        parts["plinth"], (0, 0, -12), 4, [parts["chassis"]])
    sweep_fail = {name: round(value, 4) for name, value in sweeps.items() if value > EPS}
    check("assembly order insertion sweeps", not sweep_fail,
          overlaps_mm3=sweep_fail, paths=len(sweeps))

    leads = wire_path()
    wire_obstacles = [parts[name] for name in (
        "chassis", "front_baffle", "clamp_ring", "stopper_bridge", "divider",
        "amp_pocket", "esp_sled", "roof")]
    wire_obstacles.append(drum_only)
    wire_hits = {name: round(clash(leads, solid), 4)
                 for name, solid in zip(
                     ("chassis", "front_baffle", "clamp_ring", "stopper_bridge", "divider",
                      "amp_pocket", "esp_sled", "roof", "driver"),
                     wire_obstacles)
                 if clash(leads, solid) > EPS}
    check("wire path from driver to amplifier", not wire_hits,
          overlaps_mm3=wire_hits, wire_diameter_mm=2.4)

    report = c.OUT / "fit_report.json"
    report.write_text(json.dumps(result, indent=2) + "\n")
    if any(not item["pass"] for item in result.values()):
        raise SystemExit(f"Export verification failed. See {report}")
    return parts
