"""Geometry checks on the reimported STEP parts and bed-oriented STL meshes."""
import json
import math

import cadquery as cq
import numpy as np
import trimesh

import case as c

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


def usb_plug():
    # Straight plug: shell enters the receptacle, overmold seats on the recess floor.
    shell = c.window(c.USB_X, c.USB_Z, *c.USB_SHELL, 0.4,
                     c.ESP_USB_Y - c.USB_SHELL_LEN, c.BACK + 18)
    mold = c.window(c.USB_X, c.USB_Z, *c.USB_OVERMOLD, 1.0,
                    c.ESP_USB_Y, c.ESP_USB_Y + 14)
    return shell.fuse(mold)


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
            outer_only = bool(np.all(radial > 46.5))
        allowed = 0.05 if name != "clamp_ring" else 420.0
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

    check("stopper depth from 25 mm driver",
          abs(c.STOPPER_DEPTH - 18.85) < EPS
          and abs((bridge.BoundingBox().ymin - c.CLAMP_BACK) - c.STOPPER_DEPTH) < 0.05
          and abs(bridge.distance(driver) - c.PAD_INSTALLED) < 0.05,
          stopper_depth_mm=round(c.STOPPER_DEPTH, 3),
          bridge_gap_mm=round(bridge.distance(driver), 3),
          pad_compression_pct=round(100 * (1 - c.PAD_INSTALLED / c.PAD_THICKNESS), 1))

    # Collar screws: M3x10 through a 5 mm ear engages 5 mm of a 5.2 mm hole.
    engagement = c.COLLAR_SCREW - c.EAR_THICKNESS
    screw_errors = []
    for x, z in c.CLAMP_SCREWS:
        screw = c.cy(x, z, 1.5, c.EAR_FRONT - engagement, c.EAR_BACK + 0.2)
        screw_errors.append(clash(screw, baffle) + clash(screw, collar))
        tool = c.cy(x, z, 3.2, c.EAR_BACK, c.EAR_BACK + 40)
        screw_errors.append(clash(tool, bridge) + clash(tool, driver) + clash(tool, parts["chassis"]))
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
    insertion = c.USB_SHELL_LEN - max(0.0, c.ESP_USB_Y - (c.BACK - c.USB_RECESS_DEPTH))
    check("straight USB-C cable reaches the ESP32 mouth",
          plug_hits < EPS and insertion >= 6.0
          and abs(esp.BoundingBox().ymax - c.ESP_USB_Y) < EPS,
          plug_overlap_mm3=round(plug_hits, 4),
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

    report = c.OUT / "fit_report.json"
    report.write_text(json.dumps(result, indent=2) + "\n")
    if any(not item["pass"] for item in result.values()):
        raise SystemExit(f"Export verification failed. See {report}")
    return parts
