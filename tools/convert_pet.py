"""Convert a rigged, animated glTF pet into the app's own model files.

Runs inside headless Blender (tested with Blender 5.3):

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -noaudio \
        --python tools/convert_pet.py -- \
        --input assets-src/quaternius-ultimate-animals/ShibaInu.glb \
        --out-dir Resources/Models/quaternius-shiba \
        [--smooth] [--subdivide 1] [--clips Idle,Walk]

Writes two files into --out-dir:

  model.json  Small facts: counts, joint names and parents, materials with default colors,
              clip index (name, start and end time on one shared timeline), mesh bounds.
  model.bin   Little-endian binary, in this order:
                header      "DFM2" then uint32 vertexCount, indexCount, jointCount, frameCount, vertexStride
                vertices    vertexCount x 56 bytes: position 3 x f32, normal 3 x f32,
                            weights 4 x f32, joints 4 x u16, material u16, padding u16,
                            painted color 4 x u8 (sRGB, white = none; a = gloss)
                indices     indexCount x u32 (triangles)
                inverseBind jointCount x 16 f32 (4x4, column major)
                restPose    jointCount x 10 f32 (translation xyz, rotation quaternion xyzw, scale xyz)
                frames      frameCount x jointCount x 10 f32 (same layout as restPose)

Space: meters, y up (Blender z up is turned into y up), the model's own axes.
Joints are listed parents first, and every local transform is relative to the parent joint
(the root's is relative to model space). Skinning: palette[j] = global[j] * inverseBind[j].
Clips sit end to end on one timeline at the source frame rate; the app slices it by time.
"""

import argparse
import json
import os
import struct
import sys

import bpy
from mathutils import Matrix

# Blender is z up; the app is y up: (x, y, z) -> (x, z, -y).
Z_UP_TO_Y_UP = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))
VERTEX_STRIDE = 56
MAX_INFLUENCES = 4


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--input", required=True, help="source .glb or .gltf")
    p.add_argument("--out-dir", required=True, help="folder for model.json and model.bin")
    p.add_argument("--clips", default="", help="comma separated clip names to keep (default: all)")
    p.add_argument("--smooth", action="store_true", help="merge vertices and use smooth shading")
    p.add_argument("--subdivide", type=int, default=0, help="subdivision levels to bake in (0 = none)")
    return p.parse_args(argv)


def log(msg):
    print(f"[convert_pet] {msg}", flush=True)


def set_action(obj, action):
    """Assigns an action, including its slot on Blender 4.4+ (slotted actions)."""
    ad = obj.animation_data or obj.animation_data_create()
    ad.action = action
    if action is not None and hasattr(ad, "action_slot") and len(getattr(action, "slots", [])) > 0:
        if ad.action_slot is None:
            ad.action_slot = action.slots[0]


def reset_pose(arm):
    """Back to the rest pose. A clip only keys some bones; the rest must not keep old values."""
    for pb in arm.pose.bones:
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)


def bones_parents_first(arm):
    order = []

    def visit(bone):
        order.append(bone)
        for child in bone.children:
            visit(child)

    for bone in arm.data.bones:
        if bone.parent is None:
            visit(bone)
    return order


def local_values(globals_by_index, parents):
    """Turns global 4x4 matrices into parent-relative (translation, quaternion xyzw, scale)."""
    out = []
    for j, g in enumerate(globals_by_index):
        p = parents[j]
        local = g if p < 0 else globals_by_index[p].inverted() @ g
        t, q, s = local.decompose()
        out.extend((t.x, t.y, t.z, q.x, q.y, q.z, q.w, s.x, s.y, s.z))
    return out


def linear_to_srgb_hex(rgb):
    def enc(c):
        c = max(0.0, min(1.0, c))
        c = c * 12.92 if c <= 0.0031308 else 1.055 * (c ** (1 / 2.4)) - 0.055
        return int(round(c * 255))
    return "#%02X%02X%02X" % tuple(enc(c) for c in rgb[:3])


def material_color(material):
    """Base color from the Principled BSDF (linear), or the viewport color."""
    if material and material.node_tree:
        for node in material.node_tree.nodes:
            if node.type == "BSDF_PRINCIPLED":
                return tuple(node.inputs["Base Color"].default_value)[:3]
    return tuple(material.diffuse_color)[:3] if material else (0.8, 0.8, 0.8)


def main():
    args = parse_args()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(
        filepath=os.path.abspath(args.input),
        merge_vertices=args.smooth,
        import_shading="SMOOTH" if args.smooth else "NORMALS",
        disable_bone_shape=True,
    )
    scene = bpy.context.scene
    fps = scene.render.fps / scene.render.fps_base

    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    meshes = [o for o in bpy.data.objects
              if o.type == "MESH" and any(m.type == "ARMATURE" for m in o.modifiers)]
    for stray in [o for o in bpy.data.objects if o.type == "MESH" and o not in meshes]:
        bpy.data.objects.remove(stray)
    if len(meshes) != 1:
        raise SystemExit(f"expected one skinned mesh, found {[m.name for m in meshes]}")
    mesh_obj = meshes[0]
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"

    bones = bones_parents_first(arm)
    index_of = {b.name: i for i, b in enumerate(bones)}
    parents = [index_of[b.parent.name] if b.parent else -1 for b in bones]
    to_model = Z_UP_TO_Y_UP @ arm.matrix_world
    log(f"armature {arm.name}: {len(bones)} joints; mesh {mesh_obj.name}")

    # Clips (FBX2glTF duplicates each one as "Armature|Name"; skip those).
    wanted = [c.strip() for c in args.clips.split(",") if c.strip()]
    actions = [a for a in bpy.data.actions if "|" not in a.name]
    if wanted:
        by_name = {a.name: a for a in actions}
        missing = [w for w in wanted if w not in by_name]
        if missing:
            raise SystemExit(f"clips not found: {missing}; available: {sorted(by_name)}")
        actions = [by_name[w] for w in wanted]
    else:
        actions.sort(key=lambda a: a.name)

    # Sample every clip into model-space joint matrices, then into local values.
    frames = []
    clips = []
    for action in actions:
        set_action(arm, None)
        reset_pose(arm)
        set_action(arm, action)
        start, end = (int(round(v)) for v in action.frame_range)
        first = len(frames)
        for f in range(start, end + 1):
            scene.frame_set(f)
            globals_now = [to_model @ arm.pose.bones[b.name].matrix for b in bones]
            frames.append(local_values(globals_now, parents))
        last = len(frames) - 1
        clips.append({
            "name": action.name,
            "start": round(first / fps, 6),
            "end": round(last / fps, 6),
            "frames": last - first + 1,
        })
    log(f"clips: {[c['name'] for c in clips]} ({len(frames)} frames)")

    # Bind pose. Sampling happens before any mesh edits, so the mesh is still the bind shape.
    set_action(arm, None)
    reset_pose(arm)
    scene.frame_set(0)
    bind_globals = [to_model @ b.matrix_local for b in bones]
    inverse_bind = [g.inverted() for g in bind_globals]
    rest_pose = local_values(bind_globals, parents)

    if args.subdivide > 0:
        mod = mesh_obj.modifiers.new("Subdivide", "SUBSURF")
        mod.levels = mod.render_levels = args.subdivide
        with bpy.context.temp_override(object=mesh_obj, active_object=mesh_obj):
            bpy.ops.object.modifier_move_to_index(modifier=mod.name, index=0)
            bpy.ops.object.modifier_apply(modifier=mod.name)

    # Mesh: one vertex per unique (position, corner normal, material).
    me = mesh_obj.data
    me.calc_loop_triangles()
    mesh_to_model = Z_UP_TO_Y_UP @ mesh_obj.matrix_world
    normal_matrix = mesh_to_model.to_3x3().inverted_safe().transposed()
    group_to_joint = {g.index: index_of.get(g.name) for g in mesh_obj.vertex_groups}

    materials = []
    slot_to_material = []
    for slot in mesh_obj.material_slots:
        name = slot.material.name if slot.material else f"Material{len(materials)}"
        if name not in [m["name"] for m in materials]:
            materials.append({"name": name, "color": linear_to_srgb_hex(material_color(slot.material))})
        slot_to_material.append([m["name"] for m in materials].index(name))

    influences = []
    for v in me.vertices:
        pairs = [(group_to_joint.get(g.group), g.weight) for g in v.groups]
        pairs = sorted(((j, w) for j, w in pairs if j is not None and w > 0), key=lambda p: -p[1])[:MAX_INFLUENCES]
        total = sum(w for _, w in pairs) or 1.0
        pairs = [(j, w / total) for j, w in pairs] + [(0, 0.0)] * (MAX_INFLUENCES - len(pairs))
        influences.append(pairs)

    corner_normals = getattr(me, "corner_normals", None)
    vertex_bytes = bytearray()
    vertex_index = {}
    indices = []
    lo = [float("inf")] * 3
    hi = [float("-inf")] * 3
    for tri in me.loop_triangles:
        mat = slot_to_material[tri.material_index] if slot_to_material else 0
        for k in range(3):
            vi, li = tri.vertices[k], tri.loops[k]
            n = corner_normals[li].vector if corner_normals is not None else tri.split_normals[k]
            key = (vi, round(n[0], 4), round(n[1], 4), round(n[2], 4), mat)
            if key not in vertex_index:
                p = mesh_to_model @ me.vertices[vi].co
                nn = (normal_matrix @ n).normalized()
                weights = influences[vi]
                vertex_bytes += struct.pack(
                    "<3f3f4f4HHH4B", p.x, p.y, p.z, nn.x, nn.y, nn.z,
                    *[w for _, w in weights], *[j for j, _ in weights], mat, 0, 255, 255, 255, 0)
                for a in range(3):
                    lo[a], hi[a] = min(lo[a], p[a]), max(hi[a], p[a])
                vertex_index[key] = len(vertex_index)
            indices.append(vertex_index[key])

    os.makedirs(args.out_dir, exist_ok=True)
    bin_path = os.path.join(args.out_dir, "model.bin")
    with open(bin_path, "wb") as f:
        f.write(b"DFM2")
        f.write(struct.pack("<5I", len(vertex_index), len(indices), len(bones), len(frames), VERTEX_STRIDE))
        f.write(vertex_bytes)
        f.write(struct.pack(f"<{len(indices)}I", *indices))
        for m in inverse_bind:
            f.write(struct.pack("<16f", *[m[row][col] for col in range(4) for row in range(4)]))
        f.write(struct.pack(f"<{len(rest_pose)}f", *rest_pose))
        for frame in frames:
            f.write(struct.pack(f"<{len(frame)}f", *frame))

    info = {
        "format": "desktop-friends-model",
        "version": 1,
        "source": os.path.basename(args.input),
        "fps": fps,
        "frameCount": len(frames),
        "timelineDuration": round((len(frames) - 1) / fps, 6),
        "vertexCount": len(vertex_index),
        "indexCount": len(indices),
        "triangles": len(indices) // 3,
        "smooth": args.smooth,
        "subdivide": args.subdivide,
        "bounds": {"min": [round(v, 5) for v in lo], "max": [round(v, 5) for v in hi]},
        "materials": materials,
        "joints": [b.name for b in bones],
        "parents": parents,
        "clips": clips,
    }
    with open(os.path.join(args.out_dir, "model.json"), "w") as f:
        json.dump(info, f, indent=2)
        f.write("\n")
    log(f"wrote {bin_path} ({os.path.getsize(bin_path)} bytes): {len(vertex_index)} vertices, "
        f"{len(indices) // 3} triangles, {len(bones)} joints, {len(frames)} frames at {fps} fps")
    log(f"bounds min {info['bounds']['min']} max {info['bounds']['max']}")


main()
