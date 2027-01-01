"""Render assembly, exploded, section and collar-front PNGs.

    python render.py

Uses Blender's Python module when the blender executable is not on PATH.
Run case.py first.
"""
import argparse
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def mesh_views(destination):
    import cadquery as cq
    import case as c

    parts = {}
    for name, (shape, orientation, colour) in c.build_parts().items():
        if name in c.COUPONS:
            continue
        bounds = orientation.rotate(shape).BoundingBox()
        offset = ((bounds.xmin + bounds.xmax) / 2, (bounds.ymin + bounds.ymax) / 2, bounds.zmin)
        step = cq.importers.importStep(str(c.OUT / f"{name}.step")).val()
        solid = orientation.rotate(step.translate(offset), -1)
        parts[name] = (solid, colour)
    parts["gasket"] = (c.gasket_in_place(True), "#292b2a")
    parts["stopper_pad"] = (c.stopper_pad(True), "#252322")

    def add(name, solid, colour):
        parts[name] = solid, colour

    drum_end = c.DRUM_END
    add("driver_frame", c.ring_y(19, c.DRIVER_FRAME / 2, c.DRIVER_Y, drum_end), "#252726")
    add("surround", c.ring_y(19, 32, c.DRIVER_Y - 0.2, c.DRIVER_Y), "#343635")
    add("cone", cq.Solid.makeCone(19, 9, 4, (0, c.DRIVER_Y - 0.2, 53), (0, 1, 0)), "#434643")
    add("dustcap", cq.Solid.makeSphere(9, (0, c.DRIVER_Y + 3.8, 53), (0, -1, 0)), "#4d4f4d")
    add("driver_body", cq.Solid.makeCone(
        c.DRIVER_FRAME / 2, c.MAGNET_DIA / 2, c.DRIVER_REAR - drum_end,
        (0, drum_end, 53), (0, 1, 0)), "#464847")
    tab_solids = []
    for angle in c.TAB_MEASURED:
        tab_solids.append(c.radial_slot(
            angle, c.DRIVER_FRAME / 2 - 1.0, c.DRIVER_FRAME / 2 + c.TAB_STICKOUT,
            c.TAB_WIDTH, c.DRIVER_Y, c.DRIVER_Y + 1.2))
    tabs = tab_solids[0].fuse(*tab_solids[1:]).clean()
    add("driver_tabs", c.rotate_about_driver(tabs, -c.TAB_CLOCK), "#c4b49a")

    x, y, z = c.ESP_ORIGIN
    pcb_len = c.ESP32[1] - c.USB_CONNECTOR[1]
    add("esp32_pcb", c.block((x, y, z + 5.2), (c.ESP32[0], pcb_len, 1.6)), "#23634e")
    add("esp32_shield", c.block((x + 6, y + 8, z + 6.8), (17, 20, 4)), "#a0a5a1")
    add("esp32_headers", c.block((x + 1, y + 8, z + 1.2), (3, 32, 11)).fuse(
        c.block((x + 25, y + 8, z + 1.2), (3, 32, 11))), "#27322e")
    add("esp32_antenna", c.block((x + 4, y + 1.2, z + 6.8), (21, 7, 0.45)), "#aa9870")
    add("esp32_socket", c.block(
        (c.USB_X - 4.5, c.ESP_USB_Y - c.USB_CONNECTOR[1], c.USB_Z - 1.7),
        (9, c.USB_CONNECTOR[1], 3.4)), "#b6beb8")
    add("usb_plug", c.window(c.USB_X, c.USB_Z, *c.USB_OVERMOLD, 1.0,
                             c.ESP_USB_Y, c.ESP_USB_Y + 12), "#343738")
    add("amp", c.block(c.AMP_ORIGIN, (20, 20, 2.0)), "#3d6c95")
    add("mic", c.block(c.MIC_ORIGIN, (15, 15, 2.0)), "#207d71")

    cut_x = c.USB_X
    removal = c.box(-90, cut_x, -90, 90, -30, 120)
    explode = {
        "front_baffle": (0, -126, 0), "gasket": (0, -105, 0),
        "driver_frame": (0, -84, 0), "surround": (0, -84, 0), "cone": (0, -84, 0),
        "dustcap": (0, -84, 0), "driver_body": (0, -84, 0), "driver_tabs": (0, -84, 0),
        "clamp_ring": (0, -47, 0), "stopper_pad": (0, -37, 0), "stopper_bridge": (0, -28, 0),
        "roof": (0, 0, 39), "top_disc": (0, 0, 61),
        "mic": (0, 0, 20), "mic_pocket": (0, 0, 20), "divider": (0, 7, 19),
        "back_plate": (0, 79, 0), "rear_rail_left": (0, 45, 0),
        "rear_rail_right": (0, 45, 0), "plinth": (0, 0, -24),
        "esp_sled": (36, 18, 8), "esp32_pcb": (36, 28, 8),
        "esp32_shield": (36, 28, 8), "esp32_headers": (36, 28, 8),
        "esp32_antenna": (36, 28, 8), "esp32_socket": (36, 28, 8),
        "usb_plug": (0, 62, 8), "amp": (-34, 20, 10), "amp_pocket": (-34, 20, 0),
    }

    def geometry(shape, section=False):
        indices, vertices, cut_faces, smooth_faces = [], [], [], []
        for face in shape.Faces():
            points, triangles = face.tessellate(0.12, 0.11)
            index = len(vertices)
            vertices.extend(tuple(p) for p in points)
            if section and points and face.geomType() == "PLANE":
                if all(abs(p.x - cut_x) < 0.001 for p in points):
                    cut_faces.extend(range(len(indices), len(indices) + len(triangles)))
            if face.geomType() != "PLANE":
                smooth_faces.extend(range(len(indices), len(indices) + len(triangles)))
            indices.extend(tuple(index + v for v in tri) for tri in triangles)
        return vertices, indices, cut_faces, smooth_faces

    scenes = {name: [] for name in ("assembly", "exploded", "section", "collar_front")}
    front_names = {"clamp_ring", "driver_frame", "driver_tabs", "surround", "cone", "dustcap"}
    for name, (part, colour) in parts.items():
        mesh = geometry(part)
        scenes["assembly"].append((name, colour, (0, 0, 0), mesh))
        scenes["exploded"].append((name, colour, explode.get(name, (0, 0, 0)), mesh))
        sectioned = part.cut(removal)
        if sectioned.Solids():
            scenes["section"].append((name, colour, (0, 0, 0), geometry(sectioned, True)))
        if name in front_names:
            scenes["collar_front"].append((name, colour, (0, 0, 0), mesh))
    destination.write_text(json.dumps(scenes))


def blender_render(meshfile, output):
    import bpy
    from mathutils import Vector

    def colour(hex_value):
        srgb = [int(hex_value[i:i + 2], 16) / 255 for i in (1, 3, 5)]
        return tuple((v / 12.92 if v < 0.04045 else ((v + 0.055) / 1.055) ** 2.4)
                     for v in srgb) + (1.0,)

    def material(name, hex_value, roughness=0.48, metallic=0.0):
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        shader = mat.node_tree.nodes.get("Principled BSDF")
        shader.inputs["Base Color"].default_value = colour(hex_value)
        shader.inputs["Metallic"].default_value = metallic
        shader.inputs["Roughness"].default_value = roughness
        return mat

    def aim(obj, at):
        obj.rotation_euler = (Vector(at) - obj.location).to_track_quat("-Z", "Y").to_euler()

    def light(name, location, power, size, at):
        source = bpy.data.lights.new(name, "AREA")
        source.energy, source.shape, source.size = power, "DISK", size
        obj = bpy.data.objects.new(name, source)
        bpy.context.collection.objects.link(obj)
        obj.location = location
        aim(obj, at)

    for view, objects in json.loads(Path(meshfile).read_text()).items():
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        scene.render.engine = "CYCLES"
        scene.cycles.samples = 24
        scene.cycles.use_denoising = True
        scene.render.resolution_x = 1450 if view == "exploded" else 1250
        scene.render.resolution_y = 1060 if view == "exploded" else 1090
        scene.render.resolution_percentage = 100
        scene.world = bpy.data.worlds.new("Studio")
        scene.world.use_nodes = True
        scene.world.node_tree.nodes.get("Background").inputs[0].default_value = (0.7, 0.77, 0.85, 1)
        scene.world.node_tree.nodes.get("Background").inputs[1].default_value = 0.28
        cut_mat = material("Section faces", "#c6aa8a")
        for name, hex_value, translation, (vertices, polygons, cut_faces, smooth_faces) in objects:
            mesh = bpy.data.meshes.new(name)
            mesh.from_pydata([tuple(v / 100 for v in vertex) for vertex in vertices], [], polygons)
            mesh.update()
            obj = bpy.data.objects.new(name, mesh)
            bpy.context.collection.objects.link(obj)
            obj.location = tuple(v / 100 for v in translation)
            metallic = 0.18 if name in ("chassis", "front_baffle", "roof") else 0.0
            mesh.materials.append(material(name, hex_value, metallic=metallic))
            mesh.materials.append(cut_mat)
            for index in cut_faces:
                mesh.polygons[index].material_index = 1
            for index in smooth_faces:
                mesh.polygons[index].use_smooth = True
            bpy.context.view_layer.objects.active = obj
            obj.select_set(True)
            bpy.ops.object.mode_set(mode="EDIT")
            bpy.ops.mesh.select_all(action="SELECT")
            bpy.ops.mesh.remove_doubles(threshold=0.000003)
            bpy.ops.mesh.normals_make_consistent(inside=False)
            bpy.ops.object.mode_set(mode="OBJECT")
            obj.select_set(False)
            modifier = obj.modifiers.new("Edge highlights", "BEVEL")
            modifier.width, modifier.segments = 0.0008, 2
            modifier.affect = "EDGES"

        ground = -0.10 if view != "exploded" else -0.342
        bpy.ops.mesh.primitive_plane_add(size=200, location=(0, 0, ground))
        bpy.context.object.data.materials.append(material("Studio backdrop", "#c7c5be", 0.83))
        poses = {
            "assembly": ((3.1, -4, 2.7), (0, 0, 0.48)),
            "exploded": ((5.3, -3.4, 3.6), (-0.12, -0.42, 0.62)),
            "section": ((-4.2, -2.3, 2.3), (0.19, 0, 0.48)),
            "collar_front": ((0.0, -4.2, 0.53), (0.0, -0.45, 0.53)),
        }
        position, target = poses[view]
        camera = bpy.data.cameras.new("Orthographic")
        camera.type = "ORTHO"
        obj = bpy.data.objects.new("Camera", camera)
        bpy.context.collection.objects.link(obj)
        obj.location = position
        aim(obj, target)
        right = obj.rotation_euler.to_matrix() @ Vector((1, 0, 0))
        up = obj.rotation_euler.to_matrix() @ Vector((0, 1, 0))
        points = [Vector(tuple((v + d) / 100 for v, d in zip(vertex, offset)))
                  for _, _, offset, (vertices, *_) in objects for vertex in vertices]
        horizontal = [(point - obj.location).dot(right) for point in points]
        vertical = [(point - obj.location).dot(up) for point in points]
        margin = 1.18
        aspect = scene.render.resolution_x / scene.render.resolution_y
        camera.ortho_scale = margin * max(max(horizontal) - min(horizontal),
                                          aspect * (max(vertical) - min(vertical)))
        obj.location += right * (max(horizontal) + min(horizontal)) / 2
        obj.location += up * (max(vertical) + min(vertical)) / 2
        scene.camera = obj
        light("Key", (-3, -4, 5.5), 620, 4, target)
        light("Fill", (4, -1, 3), 360, 4.3, target)
        light("Rim", (0.6, 3, 4), 760, 3.4, target)
        scene.render.filepath = str(Path(output) / f"{view}.png")
        bpy.ops.render.render(write_still=True)


def launch(meshfile, output):
    blender = shutil.which("blender")
    script = Path(__file__).resolve()
    if blender:
        subprocess.run([blender, "-b", "-t", "6", "--python", str(script),
                        "--", str(meshfile), str(output)], check=True)
        return
    blender_python = shutil.which("blender-python")
    if not blender_python:
        raise SystemExit("Need blender or blender-python on PATH")
    subprocess.run([blender_python, str(script), "--", str(meshfile), str(output)], check=True)


if __name__ == "__main__":
    if "--" in sys.argv:
        blender_render(*sys.argv[sys.argv.index("--") + 1:])
    else:
        parser = argparse.ArgumentParser(description=__doc__)
        parser.parse_args()
        with tempfile.TemporaryDirectory() as temporary:
            data = Path(temporary) / "views.json"
            mesh_views(data)
            launch(data, Path(__file__).resolve().parent / "out")
