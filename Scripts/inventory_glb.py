#!/usr/bin/env python3
"""Read-only GLB inventory; never extracts or copies embedded assets."""
import argparse
import hashlib
import json
import struct
from pathlib import Path


def inventory(path: Path) -> dict:
    data = path.read_bytes()
    magic, version, declared = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or version != 2 or declared != len(data):
        raise ValueError(f"invalid GLB 2 container: {path}")
    offset = 12
    document = None
    chunks = []
    while offset < len(data):
        length, kind = struct.unpack_from("<II", data, offset)
        offset += 8
        payload = data[offset:offset + length]
        offset += length
        chunks.append({"type": f"0x{kind:08x}", "bytes": length})
        if kind == 0x4E4F534A:
            document = json.loads(payload.rstrip(b" \t\r\n\0"))
    if document is None:
        raise ValueError(f"missing JSON chunk: {path}")
    keys = ("scenes", "nodes", "meshes", "skins", "animations", "materials", "textures", "images", "accessors", "bufferViews", "buffers", "samplers", "cameras")
    names = lambda key: [value.get("name", f"{key}[{i}]") for i, value in enumerate(document.get(key, []))]
    accessors = document.get("accessors", [])
    def accessor_summary(index):
        if index is None or index >= len(accessors): return None
        value = accessors[index]
        return {key: value.get(key) for key in ("componentType", "count", "type", "min", "max", "normalized", "bufferView", "byteOffset", "sparse") if key in value}
    def texture_info(info):
        if not info: return None
        return {key: info.get(key) for key in ("index", "texCoord", "scale", "strength") if key in info}
    return {
        "path": str(path),
        "sha256": hashlib.sha256(data).hexdigest(),
        "bytes": len(data),
        "asset": document.get("asset", {}),
        "chunks": chunks,
        "extensionsUsed": document.get("extensionsUsed", []),
        "extensionsRequired": document.get("extensionsRequired", []),
        "counts": {key: len(document.get(key, [])) for key in keys},
        "names": {key: names(key) for key in keys},
        "scenes": [{"name": s.get("name", f"scenes[{i}]"), "nodes": s.get("nodes", [])} for i, s in enumerate(document.get("scenes", []))],
        "nodes": [{key: n.get(key) for key in ("name", "children", "mesh", "skin", "camera", "translation", "rotation", "scale", "matrix") if key in n} for n in document.get("nodes", [])],
        "meshes": [{"name": m.get("name", f"meshes[{i}]"), "weights": m.get("weights"), "primitives": [{"attributes": p.get("attributes", {}), "indices": p.get("indices"), "material": p.get("material"), "mode": p.get("mode", 4), "targets": p.get("targets", [])} for p in m.get("primitives", [])]} for i, m in enumerate(document.get("meshes", []))],
        "skins": [{"name": s.get("name", f"skins[{i}]"), "joints": s.get("joints", []), "skeleton": s.get("skeleton"), "inverseBindMatrices": s.get("inverseBindMatrices")} for i, s in enumerate(document.get("skins", []))],
        "animations": [{"name": a.get("name", f"animations[{i}]"), "channels": [{"sampler": c.get("sampler"), "target": c.get("target", {})} for c in a.get("channels", [])], "samplers": [{"interpolation": s.get("interpolation", "LINEAR"), "input": s.get("input"), "inputAccessor": accessor_summary(s.get("input")), "output": s.get("output"), "outputAccessor": accessor_summary(s.get("output"))} for s in a.get("samplers", [])]} for i, a in enumerate(document.get("animations", []))],
        "materials": [{"name": m.get("name", f"materials[{i}]"), "alphaMode": m.get("alphaMode", "OPAQUE"), "alphaCutoff": m.get("alphaCutoff"), "doubleSided": m.get("doubleSided", False), "baseColorTexture": texture_info(m.get("pbrMetallicRoughness", {}).get("baseColorTexture")), "metallicRoughnessTexture": texture_info(m.get("pbrMetallicRoughness", {}).get("metallicRoughnessTexture")), "normalTexture": texture_info(m.get("normalTexture")), "occlusionTexture": texture_info(m.get("occlusionTexture")), "emissiveTexture": texture_info(m.get("emissiveTexture")), "extensions": m.get("extensions", {})} for i, m in enumerate(document.get("materials", []))],
        "textures": [{"name": t.get("name", f"textures[{i}]"), "source": t.get("source"), "sampler": t.get("sampler"), "extensions": t.get("extensions", {})} for i, t in enumerate(document.get("textures", []))],
        "images": [{"name": image.get("name", f"images[{i}]"), "mimeType": image.get("mimeType"), "uri": image.get("uri"), "bufferView": image.get("bufferView"), "storage": "external" if image.get("uri") and not image.get("uri", "").startswith("data:") else "embedded"} for i, image in enumerate(document.get("images", []))],
        "accessors": [accessor_summary(i) for i in range(len(accessors))],
        "bufferViews": [{key: view.get(key) for key in ("buffer", "byteOffset", "byteLength", "byteStride", "target") if key in view} for view in document.get("bufferViews", [])],
        "buffers": [{"byteLength": b.get("byteLength"), "uri": b.get("uri"), "storage": "external" if b.get("uri") and not b.get("uri", "").startswith("data:") else "embedded"} for b in document.get("buffers", [])],
    }

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("paths", nargs="+", type=Path)
parser.add_argument("--output", type=Path)
args = parser.parse_args()
result = {"schemaVersion": 1, "readOnly": True, "files": [inventory(path) for path in args.paths]}
text = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
if args.output:
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(text)
else:
    print(text, end="")
