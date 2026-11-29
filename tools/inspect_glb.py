#!/usr/bin/env python3
"""Print a short summary of a .glb file: animations, skin joints, meshes, materials.

Usage: python3 -I tools/inspect_glb.py path/to/model.glb [--joints]

Reads only the JSON chunk and accessor min/max values. Standard library only.
"""
import json
import struct
import sys


def load_glb_json(path):
    with open(path, "rb") as f:
        magic, version, length = struct.unpack("<4sII", f.read(12))
        if magic != b"glTF":
            raise SystemExit(f"{path}: not a GLB file")
        chunk_len, chunk_type = struct.unpack("<II", f.read(8))
        if chunk_type != 0x4E4F534A:  # 'JSON'
            raise SystemExit(f"{path}: first chunk is not JSON")
        return json.loads(f.read(chunk_len)), version, length


def main():
    path = sys.argv[1]
    show_joints = "--joints" in sys.argv
    gltf, version, length = load_glb_json(path)
    accessors = gltf.get("accessors", [])
    nodes = gltf.get("nodes", [])

    print(f"{path}: glTF {version}, {length} bytes, generator: {gltf.get('asset', {}).get('generator')}")

    print("\nAnimations:")
    for anim in gltf.get("animations", []):
        duration = 0.0
        for sampler in anim["samplers"]:
            acc = accessors[sampler["input"]]
            duration = max(duration, (acc.get("max") or [0])[0])
        print(f"  {anim.get('name', '?'):28s} {duration:6.2f} s  channels={len(anim['channels'])}")

    print("\nSkins:")
    for skin in gltf.get("skins", []):
        joints = [nodes[j].get("name", f"#{j}") for j in skin["joints"]]
        print(f"  {skin.get('name', '?')}: {len(joints)} joints")
        if show_joints:
            for name in joints:
                print(f"    {name}")

    print("\nMeshes:")
    for mesh in gltf.get("meshes", []):
        for prim in mesh["primitives"]:
            attrs = prim["attributes"]
            verts = accessors[attrs["POSITION"]]["count"]
            tris = accessors[prim["indices"]]["count"] // 3 if "indices" in prim else verts // 3
            print(f"  {mesh.get('name', '?'):20s} verts={verts:5d} tris={tris:5d} "
                  f"material={prim.get('material')} attrs={sorted(attrs)}")

    print("\nMaterials:")
    for i, mat in enumerate(gltf.get("materials", [])):
        pbr = mat.get("pbrMetallicRoughness", {})
        color = [round(c, 3) for c in pbr.get("baseColorFactor", [1, 1, 1, 1])]
        tex = "texture" if "baseColorTexture" in pbr else "no texture"
        print(f"  {i}: {mat.get('name', '?'):20s} baseColor={color} {tex}")

    print(f"\nTextures: {len(gltf.get('textures', []))}, images: {len(gltf.get('images', []))}")
    scene_roots = gltf.get("scenes", [{}])[gltf.get("scene", 0)].get("nodes", [])
    print("Scene roots:", [nodes[n].get("name") for n in scene_roots])


if __name__ == "__main__":
    main()
