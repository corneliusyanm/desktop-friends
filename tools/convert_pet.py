"""Convert a rigged, animated glTF pet into a USDZ for RealityKit, plus a clip index.

Runs inside headless Blender (tested with Blender 5.3):

    /Applications/Blender.app/Contents/MacOS/Blender -b --factory-startup -noaudio \
        --python tools/convert_pet.py -- \
        --input assets-src/quaternius-ultimate-animals/ShibaInu.glb \
        --output Resources/Pets/shiba-base/model.usdz \
        --clips-out Resources/Pets/shiba-base/clips.json \
        [--smooth] [--subdivide 1]

What it does:
  1. Imports the glTF.
  2. Keeps clips whose names have no "|" (FBX2glTF exports each clip twice, once as "Armature|Name").
  3. Lays all clips end to end on one timeline (with a short gap), keyed per bone at the source rate.
  4. Exports one USDZ: Y up, meters, skeleton, skinned mesh, materials, and that single timeline.
  5. Writes a clip index (JSON): clip name, start and end time in seconds, frame count.

The app slices the timeline by those time ranges. See CLAUDE.md, "Clip strategy".
"""

import argparse
import json
import os
import sys

import bpy


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--input", required=True, help="source .glb or .gltf")
    p.add_argument("--output", required=True, help="destination .usdz")
    p.add_argument("--clips-out", required=True, help="destination clip index .json")
    p.add_argument("--clips", default="", help="comma separated clip names to keep (default: all)")
    p.add_argument("--gap", type=int, default=2, help="empty frames between clips")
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


def sample_clip(scene, arm, bones, action):
    """Returns per-frame local pose values (location, quaternion, scale) for each bone."""
    set_action(arm, None)
    reset_pose(arm)
    set_action(arm, action)
    start, end = (int(round(v)) for v in action.frame_range)
    frames = []
    for f in range(start, end + 1):
        scene.frame_set(f)
        frames.append({
            b: (arm.pose.bones[b].location.copy(),
                arm.pose.bones[b].rotation_quaternion.copy(),
                arm.pose.bones[b].scale.copy())
            for b in bones
        })
    return frames


def main():
    args = parse_args()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.edit.keyframe_new_interpolation_type = "LINEAR"

    bpy.ops.import_scene.gltf(
        filepath=os.path.abspath(args.input),
        merge_vertices=args.smooth,
        import_shading="SMOOTH" if args.smooth else "NORMALS",
        disable_bone_shape=True,
    )
    scene = bpy.context.scene
    fps = scene.render.fps / scene.render.fps_base

    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    meshes = [o for o in bpy.data.objects if o.type == "MESH" and any(m.type == "ARMATURE" for m in o.modifiers)]
    for stray in [o for o in bpy.data.objects if o.type == "MESH" and o not in meshes]:
        bpy.data.objects.remove(stray)
    deform = [b.name for b in arm.data.bones if b.use_deform]
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
    log(f"armature {arm.name}: {len(arm.data.bones)} bones, {len(deform)} deform; meshes: {[m.name for m in meshes]}")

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
    log(f"clips: {[a.name for a in actions]}")

    # Sample every clip first, then build one timeline action from the samples.
    samples = {a.name: sample_clip(scene, arm, deform, a) for a in actions}

    timeline = bpy.data.actions.new("Timeline")
    set_action(arm, None)
    set_action(arm, timeline)
    index = []
    frame = 0
    for a in actions:
        start = frame
        for pose in samples[a.name]:
            for b, (loc, rot, scl) in pose.items():
                pb = arm.pose.bones[b]
                pb.location, pb.rotation_quaternion, pb.scale = loc, rot, scl
                pb.keyframe_insert("location", frame=frame, group=b)
                pb.keyframe_insert("rotation_quaternion", frame=frame, group=b)
                pb.keyframe_insert("scale", frame=frame, group=b)
            frame += 1
        end = frame - 1
        index.append({
            "name": a.name,
            "start": round(start / fps, 5),
            "end": round(end / fps, 5),
            "frames": end - start + 1,
        })
        frame += args.gap
    scene.frame_start = 0
    scene.frame_end = frame - args.gap - 1

    # Remove the source clips so only the timeline is exported.
    for a in actions:
        bpy.data.actions.remove(a)
    for a in [a for a in bpy.data.actions if a is not timeline]:
        bpy.data.actions.remove(a)
    set_action(arm, timeline)

    if args.subdivide > 0:
        for m in meshes:
            mod = m.modifiers.new("Subdivide", "SUBSURF")
            mod.levels = mod.render_levels = args.subdivide
            with bpy.context.temp_override(object=m, active_object=m):
                bpy.ops.object.modifier_move_to_index(modifier=mod.name, index=0)
                bpy.ops.object.modifier_apply(modifier=mod.name)

    scene.frame_set(0)
    dims = meshes[0].dimensions if meshes else arm.dimensions
    tris = sum(len(p.vertices) - 2 for m in meshes for p in m.data.polygons)

    os.makedirs(os.path.dirname(os.path.abspath(args.output)), exist_ok=True)
    bpy.ops.wm.usd_export(
        filepath=os.path.abspath(args.output),
        selected_objects_only=False,
        export_animation=True,
        export_armatures=True,
        only_deform_bones=True,
        export_meshes=True,
        export_materials=True,
        generate_preview_surface=True,
        export_normals=True,
        export_uvmaps=True,
        export_shapekeys=False,
        export_cameras=False,
        export_lights=False,
        export_curves=False,
        export_hair=False,
        export_volumes=False,
        export_points=False,
        triangulate_meshes=True,
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        root_prim_path="/root",
    )

    info = {
        "source": os.path.basename(args.input),
        "fps": fps,
        "timelineDuration": round(scene.frame_end / fps, 5),
        "triangles": tris,
        "meshDimensionsBlender": [round(v, 4) for v in dims],
        "smooth": args.smooth,
        "subdivide": args.subdivide,
        # Material order matches RealityKit's ModelComponent.materials (checked in M0 by
        # triangle counts per mesh part). The app recolors by these names.
        "materials": [slot.material.name for slot in meshes[0].material_slots] if meshes else [],
        "joints": deform,
        "clips": index,
    }
    os.makedirs(os.path.dirname(os.path.abspath(args.clips_out)), exist_ok=True)
    with open(args.clips_out, "w") as f:
        json.dump(info, f, indent=2)
        f.write("\n")
    log(f"wrote {args.output} ({os.path.getsize(args.output)} bytes) and {args.clips_out}")
    log(f"{len(index)} clips, {tris} triangles, timeline {info['timelineDuration']} s at {fps} fps")


main()
