"""Measure the four tab-hole centres on reference/driver-front.jpg.

Angles are degrees CCW from +X, with image Y flipped so up is positive.
"""
import math
from pathlib import Path

import numpy as np
from PIL import Image

PHOTO = Path(__file__).resolve().parent / "reference" / "driver-front.jpg"
# Search seeds on the four bright hole discs. The fit itself finds the centre.
HOLE_SEEDS = {
    "upper": (1124.5, 331.5),
    "left": (573.0, 624.0),
    "lower": (730.0, 1108.0),
    "right": (1417.0, 879.0),
}
HOLE_ORDER = ("upper", "left", "lower", "right")


def _sample(gray, x, y):
    height, width = gray.shape
    x0, y0 = int(math.floor(x)), int(math.floor(y))
    if not (0 <= x0 < width - 1 and 0 <= y0 < height - 1):
        return 0.0
    fx, fy = x - x0, y - y0
    return float(
        gray[y0, x0] * (1 - fx) * (1 - fy)
        + gray[y0, x0 + 1] * fx * (1 - fy)
        + gray[y0 + 1, x0] * (1 - fx) * fy
        + gray[y0 + 1, x0 + 1] * fx * fy
    )


def _fit_circle(points):
    matrix = np.array([[2 * x, 2 * y, 1.0] for x, y in points])
    rhs = np.array([x * x + y * y for x, y in points])
    cx, cy, constant = np.linalg.lstsq(matrix, rhs, rcond=None)[0]
    radius = math.sqrt(max(constant + cx * cx + cy * cy, 0.0))
    return float(cx), float(cy), float(radius)


def fit_drum(gray):
    # Outer drum edge: the last strong brightness rise while walking outward.
    cx, cy, radius = 990.7, 754.2, 488.0
    points = []
    for _ in range(3):
        samples = []
        for deg in np.linspace(0, 360, 360, endpoint=False):
            angle = math.radians(float(deg))
            prev = _sample(gray, cx + (radius - 36) * math.cos(angle),
                           cy + (radius - 36) * math.sin(angle))
            last = None
            for radial in np.linspace(radius - 34, radius + 22, 113):
                value = _sample(gray, cx + radial * math.cos(angle),
                                cy + radial * math.sin(angle))
                if value - prev > 12:
                    last = float(radial) - 0.25
                prev = value
            if last is not None:
                samples.append((last, angle))
        median = float(np.median([radial for radial, _ in samples]))
        points = [
            (cx + radial * math.cos(angle), cy + radial * math.sin(angle))
            for radial, angle in samples if abs(radial - median) < 8
        ]
        cx, cy, radius = _fit_circle(points)
    residual = [math.hypot(x - cx, y - cy) - radius for x, y in points]
    return cx, cy, radius, float(np.std(residual))


def _hole_edge(gray, sx, sy):
    peak = max(_sample(gray, sx + dx, sy + dy) for dx in range(-3, 4) for dy in range(-3, 4))
    floor = max(40.0, 0.45 * peak)
    edge = []
    for deg in np.linspace(0, 360, 72, endpoint=False):
        angle = math.radians(float(deg))
        last = 0.0
        for radial in np.linspace(0.5, 18.0, 71):
            value = _sample(gray, sx + radial * math.cos(angle), sy + radial * math.sin(angle))
            if value < floor:
                edge.append((sx + last * math.cos(angle), sy + last * math.sin(angle)))
                break
            last = float(radial)
    if len(edge) < 40:
        raise RuntimeError(f"Hole edge fit failed near ({sx:.1f}, {sy:.1f})")
    return _fit_circle(edge)


def fit_hole(gray, seed):
    hx, hy, radius = _hole_edge(gray, *seed)
    # Recentre once. Keep the first fit if the second walks off the disc.
    rx, ry, rr = _hole_edge(gray, hx, hy)
    if math.hypot(rx - hx, ry - hy) <= 4.0 and 6.0 <= rr <= 16.0:
        return rx, ry, rr
    return hx, hy, radius


def measure(path=PHOTO):
    image = Image.open(path)
    gray = np.asarray(image).astype(np.float32).mean(axis=2)
    if gray.shape != (1536, 2048):
        raise RuntimeError(f"Expected a 2048x1536 photo, got {gray.shape[1]}x{gray.shape[0]}")
    drum_x, drum_y, drum_r, drum_std = fit_drum(gray)
    holes = {}
    for name in HOLE_ORDER:
        hx, hy, hr = fit_hole(gray, HOLE_SEEDS[name])
        radius_px = math.hypot(hx - drum_x, hy - drum_y)
        angle = math.degrees(math.atan2(-(hy - drum_y), hx - drum_x)) % 360.0
        holes[name] = {
            "x_px": round(hx, 2),
            "y_px": round(hy, 2),
            "disc_radius_px": round(hr, 2),
            "radius_px": round(radius_px, 2),
            "angle_deg": round(angle, 2),
        }
    ordered = sorted(HOLE_ORDER, key=lambda name: holes[name]["angle_deg"])
    gaps = []
    for index, name in enumerate(ordered):
        nxt = ordered[(index + 1) % 4]
        gap = (holes[nxt]["angle_deg"] - holes[name]["angle_deg"]) % 360.0
        gaps.append(round(gap, 2))
    scale = 43.3 / drum_r
    chords = []
    for index, name in enumerate(ordered):
        nxt = ordered[(index + 1) % 4]
        dx = holes[name]["x_px"] - holes[nxt]["x_px"]
        dy = holes[name]["y_px"] - holes[nxt]["y_px"]
        chords.append(round(math.hypot(dx, dy) * scale, 2))
    diagonals = []
    for index in range(2):
        a, b = holes[ordered[index]], holes[ordered[index + 2]]
        diagonals.append(round(math.hypot(a["x_px"] - b["x_px"], a["y_px"] - b["y_px"]) * scale, 2))
    hole_circle_mm = round(sum(holes[name]["radius_px"] for name in HOLE_ORDER) / 4 * scale, 2)
    return {
        "photo": path.name,
        "size_px": [2048, 1536],
        "drum_centre_px": [round(drum_x, 2), round(drum_y, 2)],
        "drum_radius_px": round(drum_r, 2),
        "drum_fit_std_px": round(drum_std, 2),
        "holes": holes,
        "angles_deg": [holes[name]["angle_deg"] for name in HOLE_ORDER],
        "gaps_deg": gaps,
        "neighbour_chords_mm": chords,
        "diagonals_mm": diagonals,
        "hole_circle_radius_mm": hole_circle_mm,
    }


if __name__ == "__main__":
    result = measure()
    print(f"drum centre {result['drum_centre_px']} px, radius {result['drum_radius_px']} px")
    for name in HOLE_ORDER:
        hole = result["holes"][name]
        print(f"{name} hole ({hole['x_px']}, {hole['y_px']}) px, "
              f"radius {hole['radius_px']} px, angle {hole['angle_deg']} deg")
    print("gaps", result["gaps_deg"])
    print("neighbour chords mm", result["neighbour_chords_mm"])
    print("diagonals mm", result["diagonals_mm"])
    print("hole circle mm", result["hole_circle_radius_mm"])
