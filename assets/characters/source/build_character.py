"""Builds the player's body: character.glb, plus an editable character.blend.

Run from the project folder:
    blender --background --factory-startup --python assets/characters/source/build_character.py

A plain white figure: egg-shaped head with two eyes, tube arms and legs with round ends.

Blender space here: +X is the character's right, +Y is forward, +Z is up. glTF export turns that
into Godot's -Z forward. Units are metres.
"""

import math
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Quaternion, Vector

SOURCE_DIR = Path(__file__).resolve().parent
OUTPUT_DIR = SOURCE_DIR.parent
FPS = 30

# --- Skeleton ------------------------------------------------------------------------------------
# name: (parent, head, tail)
BONES = {
    "Hips": (None, (0, 0, 0.98), (0, 0, 1.10)),
    "Spine": ("Hips", (0, 0, 1.10), (0, 0, 1.32)),
    "Chest": ("Spine", (0, 0, 1.32), (0, 0, 1.64)),
    "Neck": ("Chest", (0, 0, 1.64), (0, 0, 1.80)),
    "Head": ("Neck", (0, 0, 1.80), (0, 0, 2.20)),
}
for _side, _x in (("Left", -1), ("Right", 1)):
    BONES[f"{_side}UpperArm"] = ("Chest", (0.21 * _x, 0, 1.55), (0.48 * _x, -0.02, 1.23))
    BONES[f"{_side}LowerArm"] = (f"{_side}UpperArm", (0.48 * _x, -0.02, 1.23), (0.75 * _x, 0.02, 0.91))
    BONES[f"{_side}Hand"] = (f"{_side}LowerArm", (0.75 * _x, 0.02, 0.91), (0.835 * _x, 0.03, 0.81))
    BONES[f"{_side}UpperLeg"] = ("Hips", (0.11 * _x, 0, 0.96), (0.12 * _x, 0.02, 0.52))
    BONES[f"{_side}LowerLeg"] = (f"{_side}UpperLeg", (0.12 * _x, 0.02, 0.52), (0.12 * _x, -0.01, 0.09))
    BONES[f"{_side}Foot"] = (f"{_side}LowerLeg", (0.12 * _x, -0.01, 0.09), (0.12 * _x, 0.16, 0.04))
BODY_BONES = [n for n in BONES if n != "Head"]


def head_of(name):
    return Vector(BONES[name][1])


def tail_of(name):
    return Vector(BONES[name][2])


def build_armature():
    data = bpy.data.armatures.new("Rig")
    rig = bpy.data.objects.new("Rig", data)
    bpy.context.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    for name, (parent, head, tail) in BONES.items():
        bone = data.edit_bones.new(name)
        bone.head, bone.tail = head, tail
        bone.align_roll(Vector((0, 1, 0)) if abs(bone.vector.normalized().y) < 0.7 else Vector((0, 0, 1)))
        if parent:
            bone.parent = data.edit_bones[parent]
    bpy.ops.object.mode_set(mode="OBJECT")
    return rig


# --- Meshes --------------------------------------------------------------------------------------

def material(name, color, roughness=0.75):
    found = bpy.data.materials.get(name)
    if found:
        return found
    created = bpy.data.materials.new(name)
    created.use_nodes = True
    shader = next(n for n in created.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = roughness
    created.diffuse_color = (*color, 1)
    return created


def skin_material():
    return material("Skin", (0.95, 0.95, 0.95), 0.6)


def glint():
    return material("Glint", (0.97, 0.97, 0.97))


def dark():
    return material("Dark", (0.02, 0.02, 0.025), 0.35)


def armor():
    return material("Armor", (0.17, 0.19, 0.15), 0.85)


def link(mesh, name, mat=None):
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    if mat:
        mesh.materials.append(mat)
    for polygon in mesh.polygons:
        polygon.use_smooth = True
    return obj


def ball(center, radius, mat=None, rotation=None, segments=32, rings=20):
    """An ellipsoid. radius is a number or (x, y, z)."""
    scale = Vector((radius,) * 3) if isinstance(radius, (int, float)) else Vector(radius)
    bpy.ops.mesh.primitive_uv_sphere_add(segments=segments, ring_count=rings, radius=1)
    obj = bpy.context.object
    turn = (rotation or Matrix.Identity(3)).to_4x4()
    obj.data.transform(Matrix.Translation(center) @ turn @ Matrix.Diagonal((*scale, 1)))
    if mat:
        obj.data.materials.append(mat)
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    return obj


def tube(points, radii, flatten=1.0, steps=10):
    """A string of overlapping balls along a line of points; the remesh turns it into a limb."""
    parts = []
    for index in range(len(points) - 1):
        start, end = Vector(points[index]), Vector(points[index + 1])
        for step in range(steps + 1):
            t = step / steps
            radius = radii[index] * (1 - t) + radii[index + 1] * t
            parts.append(ball(start.lerp(end, t), (radius, radius * flatten, radius), segments=20, rings=12))
    return parts


def join(parts, name):
    bpy.ops.object.select_all(action="DESELECT")
    for part in parts:
        part.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    if len(parts) > 1:
        bpy.ops.object.join()
    obj = bpy.context.object
    obj.name = obj.data.name = name
    return obj


def melt(parts, name, triangles, mat, voxel=0.014, smooth=10):
    """Fuses overlapping parts into one smooth skin with about this many triangles."""
    obj = join(parts, name)
    obj.data.materials.clear()
    remesh = obj.modifiers.new("Remesh", "REMESH")
    remesh.mode, remesh.voxel_size = "VOXEL", voxel
    soften = obj.modifiers.new("Smooth", "SMOOTH")
    soften.factor, soften.iterations = 0.5, smooth
    bpy.ops.object.convert(target="MESH")
    obj = bpy.context.object
    count = sum(len(p.vertices) - 2 for p in obj.data.polygons)
    if count > triangles:
        thin = obj.modifiers.new("Decimate", "DECIMATE")
        thin.ratio = triangles / count
        bpy.ops.object.convert(target="MESH")
        obj = bpy.context.object
    obj.data.validate()
    obj.data.materials.append(mat)
    for polygon in obj.data.polygons:
        polygon.use_smooth = True
    return obj


def build_body():
    parts = tube([(0, 0, 1.0), (0, 0, 1.16), (0, 0, 1.38), (0, 0, 1.52)], [0.205, 0.188, 0.192, 0.16], 0.82)
    # Sloping shoulders into a short, thick neck.
    parts += tube([(0, 0, 1.52), (0, 0, 1.64), (0, 0, 1.74), (0, 0, 1.86)], [0.16, 0.125, 0.102, 0.098])
    for x in (-1, 1):
        side = "Left" if x < 0 else "Right"
        shoulder, elbow, wrist = head_of(f"{side}UpperArm"), head_of(f"{side}LowerArm"), head_of(f"{side}Hand")
        parts += tube([(0.08 * x, 0, 1.54), shoulder], [0.125, 0.108], steps=5)
        # One tube down to a round hand, without fingers.
        parts += tube([shoulder, elbow, wrist, tail_of(f"{side}Hand") - (tail_of(f"{side}Hand") - wrist) * 0.3],
                      [0.106, 0.097, 0.088, 0.095])
        hip, knee, ankle = head_of(f"{side}UpperLeg"), head_of(f"{side}LowerLeg"), head_of(f"{side}Foot")
        # Straight down to a round end, without a foot.
        parts += tube([hip, knee, (ankle.x, 0, 0.108)], [0.124, 0.114, 0.108])
    return melt(parts, "BodyMesh", 6500, skin_material())


def build_armor_parts():
    """A vest around the thorax and a helmet; the game shows them while they are worn."""
    vest = join(tube([(0, 0, 1.22), (0, 0, 1.38), (0, 0, 1.52)], [0.215, 0.232, 0.2], 0.84, 8), "Vest")
    vest = melt([vest], "Vest", 1600, armor(), smooth=6)
    keep_between(vest, 1.17, 1.60, cut_arms=0.205)
    helmet = ball((0, 0, 2.0), (0.232, 0.24, 0.245), segments=28, rings=18)
    helmet.name = helmet.data.name = "Helmet"
    helmet.data.materials.append(armor())
    keep_between(helmet, 2.075, 9.0)
    for obj, thickness in ((vest, 0.03), (helmet, 0.022)):
        shell = obj.modifiers.new("Shell", "SOLIDIFY")
        shell.thickness, shell.offset = thickness, 0
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.ops.object.convert(target="MESH")
    return [vest, helmet]


def keep_between(obj, bottom, top, cut_arms=None):
    import bmesh
    edit = bmesh.new()
    edit.from_mesh(obj.data)
    planes = [((0, 0, bottom), (0, 0, -1)), ((0, 0, top), (0, 0, 1))]
    if cut_arms:
        planes += [((cut_arms, 0, 0), (1, 0, 0)), ((-cut_arms, 0, 0), (-1, 0, 0))]
    for point, normal in planes:
        geometry = edit.verts[:] + edit.edges[:] + edit.faces[:]
        bmesh.ops.bisect_plane(edit, geom=geometry, plane_co=point, plane_no=normal, clear_outer=True)
    edit.to_mesh(obj.data)
    edit.free()


def build_eyes(spread, height, forward, size):
    eyes = []
    for x in (-1, 1):
        eyes.append(ball((spread * x, forward, height), size, dark(), segments=16, rings=10))
        eyes.append(ball((spread * x + 0.009, forward + size[1] * 0.85, height + size[2] * 0.4), 0.0075, glint(), segments=8, rings=6))
    return eyes


def build_head():
    # An egg, a little wider at the top.
    skull = melt([
        ball((0, 0, 2.005), (0.2, 0.2, 0.2)),
        ball((0, 0, 1.935), (0.168, 0.168, 0.165)),
    ], "Skull", 1900, skin_material(), smooth=12)
    return join([skull, *build_eyes(0.066, 2.03, 0.178, (0.021, 0.013, 0.038))], "HeadMesh")


# --- Skinning ------------------------------------------------------------------------------------

def distance_to_bone(point, name):
    start, end = head_of(name), tail_of(name)
    along = end - start
    t = max(0.0, min(1.0, (point - start).dot(along) / along.length_squared))
    return (point - start - along * t).length


def skin(obj, rig, bones, sharpness=6.0):
    """Weights each vertex to its nearest bones, so joints bend softly."""
    groups = {name: obj.vertex_groups.new(name=name) for name in bones}
    for vertex in obj.data.vertices:
        distances = sorted((distance_to_bone(vertex.co, name), name) for name in bones)
        nearest = max(distances[0][0], 0.001)
        weights = [((nearest / max(d, 0.001)) ** sharpness, name) for d, name in distances[:4]]
        total = sum(w for w, _ in weights)
        for weight, name in weights:
            if weight / total > 0.02:
                groups[name].add([vertex.index], weight / total, "REPLACE")
    attach(obj, rig)


def skin_body(obj, rig):
    """Blender's heat weights: they follow the inside of the body, so an arm never drags the hip."""
    bpy.ops.object.select_all(action="DESELECT")
    keep = set(BODY_BONES)
    for bone in rig.data.bones:
        bone.use_deform = bone.name in keep
    obj.select_set(True)
    rig.select_set(True)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.parent_set(type="ARMATURE_AUTO")
    for bone in rig.data.bones:
        bone.use_deform = True
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.vertex_group_limit_total(group_select_mode="ALL", limit=4)
    bpy.ops.object.vertex_group_normalize_all(lock_active=False)
    loose = [v.index for v in obj.data.vertices if sum(g.weight for g in v.groups) < 0.01]
    if loose:
        raise RuntimeError(f"{len(loose)} body vertices got no weight")


def attach(obj, rig):
    obj.parent = rig
    obj.modifiers.new("Armature", "ARMATURE").object = rig


# --- Animation -----------------------------------------------------------------------------------

def frame_from(direction, forward):
    y = direction.normalized()
    x = y.cross(forward).normalized()
    return Matrix((x, y, x.cross(y))).transposed()


class Pose:
    """One frame, worked out in armature space: turn bones, then place the feet with IK."""

    def __init__(self, rig):
        self.rest = {bone.name: bone.matrix_local.copy() for bone in rig.data.bones}
        self.turns = {}
        self.moved = {}
        self.matrices = {}

    def head(self, name):
        parent = BONES[name][0]
        if parent is None:
            return head_of(name) + self.moved.get(name, Vector())
        return self.matrices[parent] @ self.rest[parent].inverted() @ head_of(name)

    def carried(self, name):
        """The turn a bone inherits from its parent."""
        parent = BONES[name][0]
        if parent is None:
            return Matrix.Identity(3)
        return (self.matrices[parent] @ self.rest[parent].inverted()).to_3x3()

    def place(self, name, world_turn):
        turned = world_turn @ self.rest[name].to_3x3()
        self.matrices[name] = Matrix.Translation(self.head(name)) @ turned.to_4x4()

    def turn(self, name, pitch=0.0, yaw=0.0, roll=0.0):
        """Degrees on top of the parent. pitch + leans back, yaw + turns left, roll + tips right."""
        local = (Matrix.Rotation(math.radians(yaw), 3, "Z") @ Matrix.Rotation(math.radians(pitch), 3, "X")
                 @ Matrix.Rotation(math.radians(roll), 3, "Y"))
        self.place(name, self.carried(name) @ local)

    def aim(self, name, direction, forward):
        rest_direction = tail_of(name) - head_of(name)
        rest_frame = frame_from(rest_direction, Vector((0, 1, 0)))
        self.place(name, frame_from(direction, forward) @ rest_frame.transposed())

    def leg(self, side, ankle, foot_pitch, knee_forward):
        upper, lower, foot = f"{side}UpperLeg", f"{side}LowerLeg", f"{side}Foot"
        hip = self.head(upper)
        a = (head_of(lower) - head_of(upper)).length
        b = (head_of(foot) - head_of(lower)).length
        reach = ankle - hip
        length = min(max(reach.length, 0.2), (a + b) * 0.995)
        along = reach.normalized()
        bend = math.acos(max(-1, min(1, (a * a + length * length - b * b) / (2 * a * length))))
        side_axis = along.cross(knee_forward).normalized()
        # Swings the thigh from the hip-ankle line towards the knee's side.
        thigh = Matrix.Rotation(bend, 3, side_axis) @ along
        shin = hip + along * length - (hip + thigh * a)
        self.aim(upper, thigh, knee_forward)
        self.aim(lower, shin, knee_forward)
        yaw = math.atan2(-knee_forward.x, knee_forward.y)
        self.place(foot, Matrix.Rotation(yaw, 3, "Z") @ Matrix.Rotation(math.radians(foot_pitch), 3, "X"))

    def arm(self, side, swing, out, bend):
        """swing: degrees forward; out: degrees away from the body; bend: elbow."""
        x = -1 if side == "Left" else 1
        body = self.carried(f"{side}UpperArm")

        def direction(angle):
            return body @ Vector((math.sin(math.radians(out)) * x, math.sin(math.radians(angle)) * math.cos(math.radians(out)),
                                  -math.cos(math.radians(angle)) * math.cos(math.radians(out))))
        up = body @ Vector((0, 1, 0.25)).normalized()
        self.aim(f"{side}UpperArm", direction(swing), up)
        self.aim(f"{side}LowerArm", direction(swing + bend), body @ Vector((0, 0.6, 1)).normalized())
        self.turn(f"{side}Hand")

    def basis(self, name):
        parent = BONES[name][0]
        rest = self.rest[name]
        if parent is None:
            return rest.inverted() @ self.matrices[name]
        return (self.matrices[parent] @ self.rest[parent].inverted() @ rest).inverted() @ self.matrices[name]


def foot_path(phase, duty):
    """Where a foot is in its cycle: (along the stride from 1 to -1, lift from 0 to 1)."""
    phase %= 1.0
    if phase < duty:
        return 1.0 - 2.0 * phase / duty, 0.0
    t = (phase - duty) / (1.0 - duty)
    eased = t * t * (3 - 2 * t)
    return -1.0 + 2.0 * eased, math.sin(math.pi * t)


def step_clip(direction, stride, duty, lift, hip_drop, lean, bounce, arm_swing, crouch=False, elbow=35):
    """A looping gait. direction is (right, forward); stride is half the length of a step."""
    move = Vector((direction[0], direction[1], 0))
    # Sideways the hips turn into the movement, so the legs don't cross.
    hip_yaw = -direction[0] * 38 * (1 if direction[1] >= 0 else -1)

    def pose(p, t):
        wave = math.cos(4 * math.pi * (t - duty * 0.5))
        base_hips(p, -hip_drop - bounce * 0.5 * (1 + wave), hip_yaw + 7 * direction[1] * math.sin(2 * math.pi * t),
                  crouch, lean_forward=lean * direction[1], roll=lean * 0.5 * direction[0])
        for side, offset in (("Left", 0.0), ("Right", 0.5)):
            x = -1 if side == "Left" else 1
            along, up = foot_path(t + offset, duty)
            forward = Matrix.Rotation(math.radians(hip_yaw), 3, "Z") @ Vector((0, 1, 0))
            narrow = 0.1 if not crouch else 0.13
            home = Matrix.Rotation(math.radians(hip_yaw), 3, "Z") @ Vector((narrow * x, -0.01, 0.09))
            ankle = home + move * (along * stride) + Vector((0, 0, up * lift))
            ankle.y += (0.02 if not crouch else 0.0)
            # Heel first at the front, toes last at the back.
            pitch = (14 * along if up == 0 else -38 * math.sin(math.pi * min(1, (1 - along) * 0.75))) * abs(direction[1])
            if up == 0 and along < -0.3:
                ankle.z += 0.09 * (-along - 0.3) * abs(direction[1])
                pitch = 45 * (along + 0.3) * abs(direction[1])
            p.leg(side, ankle, pitch, forward)
            swing = -arm_swing * math.cos(2 * math.pi * (t + offset - duty * 0.5 + 0.25) - math.pi / 2)
            p.arm(side, swing * abs(direction[1]) + 6, 9, elbow)
    return pose


def base_hips(p, z, yaw, crouch, lean_forward=0.0, roll=0.0):
    if crouch:
        p.moved["Hips"] = Vector((0, -0.17, z))
        p.turn("Hips", -18, yaw, roll)
        p.turn("Spine", -16, -yaw * 0.5)
        p.turn("Chest", 4, -yaw * 0.5)
        p.turn("Neck", 0)
        p.turn("Head", 30)
    else:
        p.moved["Hips"] = Vector((0, 0, z))
        p.turn("Hips", -lean_forward * 0.4, yaw, roll)
        p.turn("Spine", -lean_forward * 0.35, -yaw * 0.5)
        p.turn("Chest", -lean_forward * 0.25, -yaw * 0.5)
        p.turn("Neck", 0)
        p.turn("Head", lean_forward)


CROUCH_DROP = 0.40


def idle(p, t):
    breath = math.sin(2 * math.pi * t)
    base_hips(p, -0.012 - 0.004 * breath, 0, False)
    p.leg("Left", Vector((-0.13, 0.05, 0.09)), 0, Vector((-0.16, 1, 0)).normalized())
    p.leg("Right", Vector((0.13, -0.06, 0.09)), 0, Vector((0.22, 1, 0)).normalized())
    for side in ("Left", "Right"):
        p.arm(side, 3 + breath, 10, 16)


def crouch_idle(p, t):
    breath = math.sin(2 * math.pi * t)
    base_hips(p, -CROUCH_DROP - 0.004 * breath, 0, True)
    p.leg("Left", Vector((-0.15, 0.2, 0.09)), 0, Vector((-0.25, 1, 0)).normalized())
    p.leg("Right", Vector((0.15, -0.24, 0.15)), -38, Vector((0.3, 1, 0)).normalized())
    for side in ("Left", "Right"):
        p.arm(side, 28 + breath, 14, 45)


def jump(p, t):
    """Going up: one knee pulled up, arms thrown up."""
    base_hips(p, 0.0, 0, False, lean_forward=6)
    p.leg("Left", Vector((-0.12, 0.22, 0.42)), -12, Vector((-0.1, 1, 0)).normalized())
    p.leg("Right", Vector((0.12, -0.14, 0.12)), -40, Vector((0.1, 1, 0)).normalized())
    p.arm("Left", 60, 30, 50)
    p.arm("Right", 35, 38, 55)


def fall(p, t):
    """Coming down: legs reach for the ground, arms out for balance."""
    base_hips(p, 0.0, 0, False, lean_forward=4)
    p.leg("Left", Vector((-0.17, 0.16, 0.2)), 0, Vector((-0.2, 1, 0)).normalized())
    p.leg("Right", Vector((0.17, -0.06, 0.14)), -10, Vector((0.2, 1, 0)).normalized())
    p.arm("Left", 10, 62, 25)
    p.arm("Right", 0, 62, 25)


def smooth(start, end, value):
    t = max(0.0, min(1.0, (value - start) / (end - start)))
    return t * t * (3 - 2 * t)


def land(p, t):
    """The knees take the hit, then the body comes back up."""
    give = 0.55 + 0.45 * smooth(0.0, 0.25, t) if t < 0.25 else 1.0 - smooth(0.25, 1.0, t)
    base_hips(p, -0.012 - 0.26 * give, 0, False, lean_forward=20 * give)
    p.leg("Left", Vector((-0.13 - 0.04 * give, 0.05, 0.09)), 0, Vector((-0.2, 1, 0)).normalized())
    p.leg("Right", Vector((0.13 + 0.04 * give, -0.06, 0.09)), 0, Vector((0.25, 1, 0)).normalized())
    for side in ("Left", "Right"):
        p.arm(side, 3 + 14 * give, 10 + 28 * give, 16 + 24 * give)


def punch(p, t):
    """A straight right: contact comes a fifth of the way in."""
    hit = smooth(0.06, 0.2, t) * (1 - smooth(0.35, 0.85, t))
    cocked = smooth(0.0, 0.06, t) * (1 - smooth(0.06, 0.2, t))
    guard = smooth(0.0, 0.1, t) * (1 - smooth(0.7, 1.0, t))
    base_hips(p, -0.012 - 0.05 * guard, 0, False, lean_forward=14 * hit)
    # On top of base_hips: the chest turns the right shoulder into it.
    p.turn("Chest", -3 * hit, 32 * hit - 18 * cocked)
    p.turn("Neck")
    p.turn("Head", 14 * hit, -32 * hit + 18 * cocked)
    p.leg("Left", Vector((-0.13, 0.05 + 0.12 * guard, 0.09)), 0, Vector((-0.16, 1, 0)).normalized())
    p.leg("Right", Vector((0.13, -0.06 - 0.12 * guard, 0.09)), 0, Vector((0.22, 1, 0)).normalized())
    p.arm("Left", 3 + 42 * guard, 10, 16 + 74 * guard)
    p.arm("Right", 3 + 32 * guard * (1 - hit) - 50 * cocked + 82 * hit, 10 * (1 - hit), 16 + 84 * guard * (1 - hit))


def death(p, t):
    """The knees give way and the body drops onto its back."""
    buckle = smooth(0.0, 0.3, t)
    down = min(1.0, max(0.0, (t - 0.1) / 0.6)) ** 2
    settle = math.sin(math.pi * max(0.0, min(1.0, (t - 0.7) / 0.2))) * 0.03
    tip = math.radians(88) * down
    p.moved["Hips"] = Vector((0, -0.12 * buckle - 0.36 * math.sin(tip), -0.84 * (1 - math.cos(tip)) - 0.2 * buckle * (1 - down) + settle))
    p.turn("Hips", 88 * down, 0, 4 * buckle)
    p.turn("Spine", -14 * buckle * (1 - down))
    p.turn("Chest", -10 * buckle * (1 - down))
    p.turn("Neck", -6 * buckle * (1 - down))
    p.turn("Head", -18 * buckle * (1 - down), 22 * down)
    for x, side in ((-1, "Left"), (1, "Right")):
        reach = 0.44 if x < 0 else 0.3
        ankle = Vector(((0.13 + 0.09 * down) * x, 0.05 * -x * (1 - down) + reach * down, 0.09 + 0.02 * down))
        # One knee stays bent and drops outward.
        knee = Vector((0.35 * x * down, 1 - 0.75 * down, down)).normalized()
        p.leg(side, ankle, 60 * down, knee)
        p.arm(side, 3 + 30 * buckle * (1 - down), 10 + 30 * buckle + (32 if x < 0 else 18) * down, 16 + 20 * buckle)


# The ground speed (m/s) each gait is made for: contact length / contact time. Running and sprinting
# take the same time per cycle, so their steps stay together while the game blends them.
# Bones and meshes must not share a name: Godot would rename the bone.
def gait(speed, seconds, duty, **options):
    return seconds, lambda direction: step_clip(direction, speed * seconds * duty * 0.5, duty, **options)


RUN_TIME, _run = gait(6.0, 0.5, 0.28, lift=0.24, hip_drop=0.05, lean=9, bounce=0.045, arm_swing=34, elbow=70)
SPRINT_TIME, _sprint = gait(9.0, 0.5, 0.2, lift=0.34, hip_drop=0.06, lean=19, bounce=0.055, arm_swing=52, elbow=85)
SNEAK_TIME, _sneak = gait(3.0, 0.6667, 0.42, lift=0.11, hip_drop=CROUCH_DROP, lean=0, bounce=0.02, arm_swing=10, crouch=True, elbow=50)
CLIPS = {
    "idle": (3.0, idle),
    "run_forward": (RUN_TIME, _run((0, 1))),
    "run_back": (RUN_TIME, _run((0, -1))),
    "run_left": (RUN_TIME, _run((-1, 0))),
    "run_right": (RUN_TIME, _run((1, 0))),
    "sprint": (SPRINT_TIME, _sprint((0, 1))),
    "crouch_idle": (3.0, crouch_idle),
    "crouch_forward": (SNEAK_TIME, _sneak((0, 1))),
    "crouch_back": (SNEAK_TIME, _sneak((0, -1))),
    "crouch_left": (SNEAK_TIME, _sneak((-1, 0))),
    "crouch_right": (SNEAK_TIME, _sneak((1, 0))),
    "jump": (0.2, jump),
    "fall": (0.2, fall),
    "land": (0.4, land),
    "punch": (0.6, punch),
    "death": (1.0, death),
}
ONCE = ("jump", "fall", "land", "punch", "death")


def animate(rig):
    rig.animation_data_create()
    for bone in rig.pose.bones:
        bone.rotation_mode = "QUATERNION"
    for name, (seconds, make_pose) in CLIPS.items():
        action = bpy.data.actions.new(name + ("" if name in ONCE else "-loop"))
        action.use_fake_user = True
        rig.animation_data.action = action
        frames = round(seconds * FPS)
        previous = {}
        for frame in range(frames + 1):
            pose = Pose(rig)
            make_pose(pose, frame / frames)
            for bone in rig.pose.bones:
                if bone.name not in pose.matrices:
                    raise RuntimeError(f"{name} leaves out {bone.name}")
                position, rotation, _ = pose.basis(bone.name).decompose()
                if bone.name in previous and previous[bone.name].dot(rotation) < 0:
                    rotation.negate()
                previous[bone.name] = rotation
                bone.rotation_quaternion = rotation
                bone.keyframe_insert("rotation_quaternion", frame=frame)
                if BONES[bone.name][0] is None:
                    bone.location = position
                    bone.keyframe_insert("location", frame=frame)
        track = rig.animation_data.nla_tracks.new()
        track.name = action.name
        track.strips.new(action.name, 0, action)
        track.mute = True
    rig.animation_data.action = None
    for bone in rig.pose.bones:
        bone.matrix_basis = Matrix.Identity(4)


# --- Everything ----------------------------------------------------------------------------------

def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = FPS
    rig = build_armature()
    body = build_body()
    vest, helmet = build_armor_parts()
    head = build_head()
    skin_body(body, rig)
    skin(head, rig, ["Head"])
    skin(helmet, rig, ["Head"])
    skin(vest, rig, ["Spine", "Chest"], 3.0)
    animate(rig)
    for obj in (body, head, vest, helmet):
        print(f"{obj.name}: {sum(len(p.vertices) - 2 for p in obj.data.polygons)} triangles")
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(SOURCE_DIR / "character.blend"), compress=True)
    bpy.ops.export_scene.gltf(
        filepath=str(OUTPUT_DIR / "character.glb"), export_format="GLB", export_yup=True,
        export_animations=True, export_animation_mode="NLA_TRACKS", export_force_sampling=True,
        export_optimize_animation_size=True, export_apply=False, export_skins=True, export_texcoords=False,
    )


if __name__ == "__main__":
    build()
