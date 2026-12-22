"""Renders the app icon: a 3D stick figure writing notes at a round table.
  ~/Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -P Tools/make_icon.py -- out.png [samples]
"""
import bpy, math, sys
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
out, samples = args[0], int(args[1]) if len(args) > 1 else 160

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene


def lin(h):
    c = [(h >> s & 255) / 255 for s in (16, 8, 0)]
    return (*[x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c], 1)


def mat(name, color, rough=0.35, coat=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = lin(color)
    b.inputs["Roughness"].default_value = rough
    b.inputs["Coat Weight"].default_value = coat
    return m


def done(m, bevel=0):
    o = bpy.context.object
    o.data.materials.append(m)
    if bevel:
        mod = o.modifiers.new("b", "BEVEL")
        mod.width, mod.segments, mod.limit_method = bevel, 6, "ANGLE"
    for p in o.data.polygons:
        p.use_smooth = True
    return o


def ball(p, r, m, scale=(1, 1, 1)):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=64, ring_count=32, radius=r, location=p)
    o = done(m)
    o.scale = scale
    return o


def rod(a, b, r, m, r2=None):
    a, b = Vector(a), Vector(b)
    bpy.ops.mesh.primitive_cone_add(vertices=48, radius1=r, radius2=r if r2 is None else r2, depth=(b - a).length, location=(a + b) / 2)
    o = done(m)
    o.rotation_mode = "QUATERNION"
    o.rotation_quaternion = (b - a).to_track_quat("Z", "Y")
    return o


def limb(points, r, m):
    """A smooth bent tube with round ends."""
    c = bpy.data.curves.new("limb", "CURVE")
    c.dimensions, c.bevel_depth, c.bevel_resolution, c.resolution_u = "3D", r, 12, 24
    s = c.splines.new("BEZIER")
    s.bezier_points.add(len(points) - 1)
    for bp, p in zip(s.bezier_points, points):
        bp.co = p
        bp.handle_left_type = bp.handle_right_type = "AUTO"
    o = bpy.data.objects.new("limb", c)
    scene.collection.objects.link(o)
    c.materials.append(m)
    ball(points[0], r, m)
    ball(points[-1], r, m)


def disc(z, r, depth, m, bevel):
    bpy.ops.mesh.primitive_cylinder_add(vertices=160, radius=r, depth=depth, location=(0, 0, z - depth / 2))
    return done(m, bevel)


# Table: warm wood with grain, and a darker rim.
wood = mat("wood", 0xD9A066, 0.3, 0.4)
n, l = wood.node_tree.nodes, wood.node_tree.links
coord, mapping, noise, ramp = (n.new(t) for t in ("ShaderNodeTexCoord", "ShaderNodeMapping", "ShaderNodeTexNoise", "ShaderNodeValToRGB"))
mapping.inputs["Scale"].default_value = (0.5, 5, 1)
noise.inputs["Scale"].default_value = 1.6
ramp.color_ramp.elements[0].position, ramp.color_ramp.elements[0].color = 0.35, lin(0xC98A4E)
ramp.color_ramp.elements[1].position, ramp.color_ramp.elements[1].color = 0.68, lin(0xE8B67C)
l.new(coord.outputs["Object"], mapping.inputs["Vector"])
l.new(mapping.outputs["Vector"], noise.inputs["Vector"])
l.new(noise.outputs["Fac"], ramp.inputs["Fac"])
l.new(ramp.outputs["Color"], n["Principled BSDF"].inputs["Base Color"])
rim = mat("rim", 0x8A5226, 0.35, 0.4)
disc(0, 2.35, 0.16, wood, 0.06)
disc(-0.1, 2.42, 0.24, rim, 0.09)
rod((0, 0, -0.3), (0, 0, -2.2), 0.42, rim, 0.32)

# Stick figure, seated on the far side and leaning over the notes.
skin = mat("figure", 0xFFFFFF, 0.25, 0.5)
ink = mat("ink", 0x2A2030, 0.3, 0.3)
limb([(0, 2.35, -0.7), (0, 2.1, 0.4), (0, 1.75, 1.25)], 0.2, skin)
ball((0, 1.5, 2.12), 0.8, skin)
limb([(0, 1.85, 1.0), (1.12, 1.55, 0.55), (0.66, 0.58, 0.6)], 0.17, skin)
limb([(0, 1.85, 1.0), (-1.12, 1.5, 0.5), (-0.82, 0.35, 0.2)], 0.17, skin)
ball((0.63, 0.5, 0.6), 0.25, skin)
ball((-0.82, 0.35, 0.2), 0.22, skin)
for x in (-0.27, 0.27):
    ball((x, 0.75, 2.1), 0.13, ink, (0.8, 0.45, 1.2))

# Notepad with written lines.
paper, binding = mat("paper", 0xFFFDF6, 0.6), mat("binding", 0x1F6FB5, 0.35, 0.4)
bpy.ops.mesh.primitive_cube_add(size=1, location=(0, -0.35, 0.05))
pad = done(paper, 0.03)
pad.scale = (1.7, 1.75, 0.1)
bpy.ops.object.transform_apply(location=False, rotation=False)
bpy.ops.mesh.primitive_cube_add(size=1, location=(0, -1.2, 0.07))
strip = done(binding, 0.04)
strip.scale = (1.74, 0.24, 0.15)
bpy.ops.object.transform_apply(location=False, rotation=False)
for y, x0, x1 in ((-0.82, -0.6, 0.6), (-0.5, -0.6, 0.45), (-0.18, -0.6, 0.6), (0.14, -0.6, 0.22)):
    rod((x0, y, 0.1), (x1, y, 0.1), 0.045, ink)

# Pencil: the tip touches the end of the last line.
tip, end = Vector((0.27, 0.14, 0.12)), Vector((1.12, 0.95, 1.35))
at = lambda t: tip.lerp(end, t)
rod(tip, at(0.05), 0.0, ink, 0.035)
rod(at(0.05), at(0.18), 0.035, mat("cone", 0xF0CFA0, 0.5), 0.115)
rod(at(0.18), at(0.86), 0.115, mat("pencil", 0xFFB81C, 0.3, 0.4))
rod(at(0.86), at(0.92), 0.12, mat("ferrule", 0xC8CCD2, 0.25))
rod(at(0.92), end, 0.115, mat("eraser", 0xF28AA5, 0.5))

# Soft, neutral room light.
world = scene.world = bpy.data.worlds.new("w")
world.use_nodes = True
light = world.node_tree.nodes["Background"]
light.inputs["Color"].default_value, light.inputs["Strength"].default_value = lin(0xEEF3FA), 0.35


def aim(o, target):
    o.rotation_euler = (Vector(target) - o.location).to_track_quat("-Z", "Y").to_euler()


def area(p, power, size, color=0xFFFFFF, reflected=True):
    d = bpy.data.lights.new("a", "AREA")
    d.energy, d.size, d.color = power, size, lin(color)[:3]
    o = bpy.data.objects.new("a", d)
    o.location, o.visible_glossy = p, reflected # Unreflected lights leave no glare on the table.
    scene.collection.objects.link(o)
    aim(o, (0, 0.6, 0.6))


area((-4.5, -3.5, 7), 430, 2.5, 0xFFF4E4)
area((5, -2, 3.5), 60, 4, 0xDCE9FF, False)
area((1.5, 6, 5), 300, 2.5, 0xDCE9FF, False)

cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
scene.collection.objects.link(cam)
cam.location, cam.data.lens = (0, -9.6, 7.0), 69
aim(cam, (0, 0.35, 0.55))
scene.camera = cam

# Dark gray office wall with a rolled-plaster texture, square to the camera.
bpy.ops.mesh.primitive_plane_add(size=30, location=cam.matrix_basis @ Vector((0, 0, -15.5)))
wall = mat("wall", 0x4A4E55, 0.75)
bpy.context.object.data.materials.append(wall)
bpy.context.object.rotation_euler = cam.rotation_euler
n, l = wall.node_tree.nodes, wall.node_tree.links
coord, coarse, fine, add, bump = (n.new(t) for t in ("ShaderNodeTexCoord", "ShaderNodeTexNoise", "ShaderNodeTexNoise", "ShaderNodeMath", "ShaderNodeBump"))
coarse.inputs["Scale"].default_value, fine.inputs["Scale"].default_value = 2.2, 9
coarse.inputs["Detail"].default_value = fine.inputs["Detail"].default_value = 4
bump.inputs["Strength"].default_value, bump.inputs["Distance"].default_value = 0.5, 0.2
for t in (coarse, fine):
    l.new(coord.outputs["Object"], t.inputs["Vector"])
l.new(coarse.outputs["Fac"], add.inputs[0])
l.new(fine.outputs["Fac"], add.inputs[1])
l.new(add.outputs[0], bump.inputs["Height"])
l.new(bump.outputs[0], n["Principled BSDF"].inputs["Normal"])

scene.render.engine = "CYCLES"
try:
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "METAL"
    prefs.get_devices()
    for d in prefs.devices:
        d.use = True
    scene.cycles.device = "GPU"
except Exception as e:
    print("CPU render:", e)
scene.cycles.samples, scene.cycles.use_denoising = samples, True
scene.view_settings.view_transform = "Standard"
r = scene.render
r.resolution_x = r.resolution_y = 1024
r.image_settings.file_format, r.image_settings.color_mode, r.filepath = "PNG", "RGB", out
bpy.ops.render.render(write_still=True)
