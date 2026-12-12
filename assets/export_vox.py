#!/usr/bin/env python3
"""Export a static MagicaVoxel scene as a single textured glTF file."""

import argparse
import base64
from collections import defaultdict
from dataclasses import dataclass
from io import BytesIO
from itertools import product
import json
import math
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
import zlib


ZERO = (0, 0, 0)
UNIT = ((1, 0, 0), (0, 1, 0), (0, 0, 1))
ATLAS_SIZE = 128
SWATCH_SIZE = 8
QUANTIZATION = "KHR_mesh_quantization"
RIPPLING_SAILS = {
    f"{mast} Sail{length}"
    for mast in ("Main", "Fore")
    for length in ("", " 25%", " 50%", " 75%")
}


class VoxReader(BytesIO):
    def ints(self, count):
        return struct.unpack(f"<{count}i", self.read(4 * count))

    def integer(self):
        return self.ints(1)[0]

    def count(self):
        value = self.integer()
        if value < 0:
            raise ValueError("Invalid negative .vox count")
        return value

    def string(self):
        return self.read(self.count()).decode("utf-8", errors="replace")

    def attributes(self):
        return {self.string(): self.string() for _ in range(self.count())}


@dataclass
class Transform:
    name: str
    child: int
    layer: int
    hidden: bool
    translation: tuple
    rotation: tuple


def decode_rotation(code):
    value = int(code)
    first, second = value & 3, (value >> 2) & 3
    if first == second or first > 2 or second > 2:
        raise ValueError(f"Invalid .vox rotation {value}")
    axes = (first, second, 3 - first - second)
    return tuple(
        tuple(((-1 if value & (16 << row) else 1) if column == axis else 0)
              for column in range(3))
        for row, axis in enumerate(axes)
    )


def chunks(data):
    if data[:4] != b"VOX " or data[8:12] != b"MAIN":
        raise ValueError("Expected a MagicaVoxel .vox file")
    own_size, child_size = struct.unpack_from("<II", data, 12)
    start = 20 + own_size
    end = start + child_size
    if end != len(data):
        raise ValueError("Invalid .vox MAIN chunk length")
    while start < end:
        kind, own_size, child_size = struct.unpack_from("<4sII", data, start)
        begin = start + 12
        start = begin + own_size + child_size
        if start > end:
            raise ValueError("Truncated .vox chunk")
        yield kind, data[begin:begin + own_size]


def read_vox(path):
    sizes, models, scene, hidden_layers = [], [], {}, set()
    palette = None
    for kind, body in chunks(path.read_bytes()):
        reader = VoxReader(body)
        if kind == b"SIZE":
            sizes.append(reader.ints(3))
        elif kind == b"XYZI":
            count = reader.count()
            if len(body) != 4 + 4 * count or len(sizes) != len(models) + 1:
                raise ValueError("Invalid .vox model data")
            model = {(x, y, z): color for x, y, z, color in struct.iter_unpack("<4B", body[4:]) if color}
            if any(not all(0 <= v < size for v, size in zip(point, sizes[-1])) for point in model):
                raise ValueError("Voxel coordinates exceed their model's dimensions")
            models.append((sizes[-1], model))
        elif kind == b"RGBA":
            palette = body
        elif kind == b"nTRN":
            node_id = reader.integer()
            attrs = reader.attributes()
            child, _, layer, frames = reader.ints(4)
            first = min((reader.attributes() for _ in range(frames)), key=lambda a: int(a.get("_f", 0)))
            translation = tuple(map(int, first.get("_t", "0 0 0").split()))
            if len(translation) != 3:
                raise ValueError("Expected three .vox translation coordinates")
            scene[node_id] = Transform(attrs.get("_name", ""), child, layer, attrs.get("_hidden") == "1",
                                       translation, decode_rotation(first.get("_r", "4")))
        elif kind == b"nGRP":
            node_id = reader.integer()
            reader.attributes()
            scene[node_id] = list(reader.ints(reader.count()))
        elif kind == b"nSHP":
            node_id = reader.integer()
            reader.attributes()
            variants = [(reader.integer(), reader.attributes()) for _ in range(reader.count())]
            model_id, _ = min(variants, key=lambda pair: int(pair[1].get("_f", 0)))
            scene[node_id] = model_id
        elif kind == b"LAYR":
            layer = reader.integer()
            if reader.attributes().get("_hidden") == "1":
                hidden_layers.add(layer)

    if palette is None or len(palette) != 1024:
        raise ValueError("Expected a 256-entry RGBA palette. Resave the file in MagicaVoxel.")
    return models, scene, hidden_layers, palette


def world_axes(point):
    x, y, z = point
    return (x, z, -y)


def rotate(rotation, point):
    return tuple(sum(a * b for a, b in zip(row, point)) for row in rotation)


def transform_fields(translation, rotation, scale, mesh_scale=1.0):
    position = tuple(value * scale for value in world_axes(translation))
    if rotation == UNIT:
        fields = {"translation": position}
        if mesh_scale != 1.0:
            fields["scale"] = (mesh_scale,) * 3
        return fields
    # GLTF matrices are stored by column. B maps VOX coordinates to glTF.
    # Convert the rotation to the glTF basis via B * R * B^-1.
    inverse_basis = ((1, 0, 0), (0, 0, 1), (0, -1, 0))
    columns = [(*(value * mesh_scale for value in world_axes(rotate(rotation, axis))), 0)
               for axis in inverse_basis]
    return {"matrix": [value for column in (*columns, (*position, 1)) for value in column]}


def exposed_quads(voxels, merge_faces):
    sheets = defaultdict(set)
    for point, color in voxels.items():
        for axis in range(3):
            u_axis, v_axis = (axis + 1) % 3, (axis + 2) % 3
            for sign in (-1, 1):
                neighbor = list(point)
                neighbor[axis] += sign
                if tuple(neighbor) not in voxels:
                    plane = point[axis] + (sign > 0)
                    sheets[axis, sign, plane, color].add((point[u_axis], point[v_axis]))
    for (axis, sign, plane, color), cells in sheets.items():
        u_axis, v_axis = (axis + 1) % 3, (axis + 2) % 3
        for u, v in sorted(cells):
            if (u, v) not in cells:
                continue
            width, height = 1, 1
            if merge_faces:
                while (u + width, v) in cells:
                    width += 1
                while all((u + offset, v + height) in cells for offset in range(width)):
                    height += 1
                cells.difference_update(product(range(u, u + width), range(v, v + height)))

            corners = []
            for x, y in ((u, v), (u + width, v), (u + width, v + height), (u, v + height)):
                point = [0, 0, 0]
                point[axis], point[u_axis], point[v_axis] = plane, x, y
                corners.append(tuple(point))
            if sign < 0:
                corners.reverse()
            normal = tuple(sign * value for value in UNIT[axis])
            yield corners, normal, color, u_axis, v_axis


def palette_png(palette):
    def png_chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = bytearray()
    for row in range(16):
        scan = b"\0" + b"".join(palette[i:i + 3] * SWATCH_SIZE for i in range(row * 64, row * 64 + 64, 4))
        rows.extend(scan * SWATCH_SIZE)
    header = struct.pack(">IIBBBBB", ATLAS_SIZE, ATLAS_SIZE, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", header) +
            png_chunk(b"IDAT", zlib.compress(rows)) + png_chunk(b"IEND", b""))


class Gltf:
    def __init__(self, path, palette, scale, packed=True):
        self.binary = bytearray()
        self.scale = scale
        self.packed = packed
        self.mesh_cache = {}
        image_view = self.append_view(palette_png(palette))
        self.doc = {
            "asset": {"version": "2.0", "generator": "export_vox.py"},
            "scene": 0, "scenes": [{"name": path.stem, "nodes": []}],
            "nodes": [], "meshes": [], "accessors": [], "bufferViews": [image_view],
            "images": [{"name": "Voxel Palette", "mimeType": "image/png", "bufferView": 0}],
            "samplers": [{"magFilter": 9728, "minFilter": 9728, "wrapS": 33071, "wrapT": 33071}],
            "textures": [{"sampler": 0, "source": 0}],
            "materials": [{"name": "Voxel Palette", "pbrMetallicRoughness": {
                "baseColorTexture": {"index": 0}, "metallicFactor": 0, "roughnessFactor": 0.86}}],
        }
        if packed:
            self.doc["extensionsUsed"] = [QUANTIZATION]
            self.doc["extensionsRequired"] = [QUANTIZATION]

    def append_view(self, data):
        view = {"buffer": 0, "byteOffset": len(self.binary), "byteLength": len(data)}
        self.binary.extend(data)
        self.binary.extend(bytes(-len(data) % 4))
        return view

    def accessor(self, fmt, component, kind, target, values, *, stride=None, **fields):
        packed = struct.Struct(fmt)
        view = self.append_view(b"".join(packed.pack(*value) for value in values))
        view["target"] = target
        if stride is not None:
            view["byteStride"] = stride
        index = len(self.doc["accessors"])
        self.doc["accessors"].append({
            "bufferView": len(self.doc["bufferViews"]), "componentType": component, "type": kind,
            "count": view["byteLength"] // packed.size, **fields,
        })
        self.doc["bufferViews"].append(view)
        return index

    def add_mesh(self, name, model_id, model, pivot):
        # Keep a shared vertex grid for sails so displaced faces stay joined.
        merge_faces = name not in RIPPLING_SAILS
        key = (model_id, pivot, merge_faces)
        if key in self.mesh_cache:
            return self.mesh_cache[key]
        size, voxels = model
        # Half-voxel coordinates preserve grid-aligned pivots. Other offsets
        # keep float positions so custom pivots are not rounded.
        pack_positions = self.packed and all(
            -32767 <= -2 * origin <= 32767 - 2 * dim and (2 * origin).is_integer()
            for dim, origin in zip(size, map(float, pivot))
        )
        positions, normals, uvs, indices, vertex_ids = [], [], [], [], {}
        for corners, normal, color, u_axis, v_axis in exposed_quads(voxels, merge_faces):
            row, col = divmod(color - 1, 16)
            quad = []
            for corner in corners:
                vertex = (corner, normal, color)
                if vertex not in vertex_ids:
                    vertex_ids[vertex] = len(positions)
                    if pack_positions:
                        positions.append(world_axes(tuple(int(2 * (p - origin)) for p, origin in zip(corner, pivot))))
                    else:
                        positions.append(world_axes(tuple((p - origin) * self.scale for p, origin in zip(corner, pivot))))
                    normals.append(world_axes(normal))
                    # The margin prevents colors bleeding across palette tiles,
                    # and the planar UVs let Godot generate tangents.
                    uvs.append(((col * SWATCH_SIZE + 1.5 + 5 * corner[u_axis] / size[u_axis]) / ATLAS_SIZE,
                                (row * SWATCH_SIZE + 1.5 + 5 * corner[v_axis] / size[v_axis]) / ATLAS_SIZE))
                quad.append(vertex_ids[vertex])
            a, b, c, d = quad
            indices.extend([(a,), (b,), (c,), (a,), (c,), (d,)])
        columns = list(zip(*positions))
        bounds = {"min": list(map(min, columns)), "max": list(map(max, columns))}
        if pack_positions:
            position = self.accessor("<3h2x", 5122, "VEC3", 34962, positions, stride=8, **bounds)
        else:
            position = self.accessor("<3f", 5126, "VEC3", 34962, positions, **bounds)

        if self.packed:
            normal = self.accessor("<3bx", 5120, "VEC3", 34962,
                                   ((127 * x, 127 * y, 127 * z) for x, y, z in normals),
                                   stride=4, normalized=True)
            uv = self.accessor("<2H", 5123, "VEC2", 34962,
                               ((round(u * 65535), round(v * 65535)) for u, v in uvs),
                               normalized=True)
        else:
            normal = self.accessor("<3f", 5126, "VEC3", 34962, normals)
            uv = self.accessor("<2f", 5126, "VEC2", 34962, uvs)

        # glTF reserves the maximum integer index as a primitive restart value.
        fmt, index_type = ("<H", 5123) if len(positions) <= 65535 else ("<I", 5125)
        mesh = {"name": name, "primitives": [{
            "indices": self.accessor(fmt, index_type, "SCALAR", 34963, indices),
            "attributes": {"POSITION": position, "NORMAL": normal, "TEXCOORD_0": uv},
            "material": 0,
        }]}
        mesh_scale = self.scale / 2 if pack_positions else 1.0
        if pack_positions:
            mesh["extras"] = {"voxel_position_scale": mesh_scale}
        mesh_id = len(self.doc["meshes"])
        self.doc["meshes"].append(mesh)
        self.mesh_cache[key] = (mesh_id, mesh_scale)
        return mesh_id, mesh_scale

    def encode(self, suffix):
        buffer = {"byteLength": len(self.binary)}
        self.doc["buffers"] = [buffer]
        if suffix == ".gltf":
            buffer["uri"] = "data:application/octet-stream;base64," + base64.b64encode(self.binary).decode("ascii")
            return json.dumps(self.doc, separators=(",", ":")).encode()
        layout = json.dumps(self.doc, separators=(",", ":")).encode()
        layout += b" " * (-len(layout) % 4)
        return (struct.pack("<4sIII4s", b"glTF", 2, 28 + len(layout) + len(self.binary), len(layout), b"JSON")
                + layout + struct.pack("<I4s", len(self.binary), b"BIN\0") + self.binary)


def export(source, output, pivots, scale, packed=True):
    models, scene, hidden_layers, palette = read_vox(source)
    gltf = Gltf(source, palette, scale, packed)
    nodes = gltf.doc["nodes"]
    used_pivots = set()

    def add_shape(model_id, name, translation, rotation):
        if not 0 <= model_id < len(models):
            raise ValueError(f"Unknown voxel model {model_id}")
        size, voxels = models[model_id]
        if not voxels:
            return []
        name = name or f"Model {model_id + 1}"
        offset = pivots.get(name, ZERO)
        if name in pivots:
            used_pivots.add(name)
        # Rebase vertices by the offset and move the node origin by the same
        # amount in its parent frame, keeping the visible placement intact.
        pivot = tuple(dim // 2 + delta for dim, delta in zip(size, offset))
        position = tuple(a + b for a, b in zip(translation, rotate(rotation, offset)))
        mesh, mesh_scale = gltf.add_mesh(name, model_id, models[model_id], pivot)
        nodes.append({"name": name, "mesh": mesh, **transform_fields(position, rotation, scale, mesh_scale)})
        return [len(nodes) - 1]

    def visit(node_id):
        entry = scene[node_id]
        if isinstance(entry, int):
            return add_shape(entry, "", ZERO, UNIT)
        if isinstance(entry, list):
            return [child for member in entry for child in visit(member)]
        if entry.hidden or entry.layer in hidden_layers:
            return []
        child = scene[entry.child]
        if isinstance(child, int):
            return add_shape(child, entry.name, entry.translation, entry.rotation)
        children = visit(entry.child)
        if not children or (not entry.name and entry.translation == ZERO and entry.rotation == UNIT):
            return children
        nodes.append({"name": entry.name or f"Group {node_id}", "children": children,
                      **transform_fields(entry.translation, entry.rotation, scale)})
        return [len(nodes) - 1]

    if scene:
        referenced = {entry.child for entry in scene.values() if isinstance(entry, Transform)}
        referenced.update(child for entry in scene.values() if isinstance(entry, list) for child in entry)
        roots = [child for node_id in scene if node_id not in referenced for child in visit(node_id)]
    else:
        roots = [child for model_id in range(len(models)) for child in add_shape(model_id, "", ZERO, UNIT)]
    if not roots:
        raise ValueError("The scene contains no visible voxels")
    gltf.doc["scenes"][0]["nodes"] = roots
    with TemporaryDirectory(dir=output.parent) as temp:
        staged = Path(temp) / output.name
        staged.write_bytes(gltf.encode(output.suffix.lower()))
        staged.replace(output)
    for name in sorted(pivots.keys() - used_pivots):
        print(f"Pivot entry unused (object is hidden, renamed, or missing): {name}")
    print(f"Wrote {output} with {sum('mesh' in node for node in nodes)} objects")


def main():
    parser = argparse.ArgumentParser(description=__doc__, epilog=(
        "An optional <input-stem>.pivots.json maps object names to [x, y, z] offsets in "
        "voxel units relative to each model's center. Names must match MagicaVoxel. "
        "Visible objects are exported from the first frame."
    ))
    parser.add_argument("source", type=Path, help="MagicaVoxel .vox scene")
    parser.add_argument("-o", "--output", type=Path, help="Single .glb or embedded .gltf file (default: <input-stem>-export.glb)")
    parser.add_argument("--scale", type=float, default=0.25, help="Meters per voxel (default: 0.25)")
    parser.add_argument("--unpacked", action="store_true",
                        help="Use float vertices for importers without KHR_mesh_quantization support")
    args = parser.parse_args()
    output = args.output or args.source.with_name(args.source.stem + "-export.glb")
    if output.suffix.lower() not in {".glb", ".gltf"}:
        parser.error("output must end in .glb or .gltf")
    if not math.isfinite(args.scale) or args.scale <= 0:
        parser.error("--scale must be positive and finite")
    if args.source.resolve() == output.resolve():
        parser.error("output must differ from the input file")
    try:
        sidecar = args.source.with_suffix(".pivots.json")
        pivots = json.loads(sidecar.read_text()) if sidecar.exists() else {}
        if not isinstance(pivots, dict) or any(
            not isinstance(offset, list) or len(offset) != 3 or
            not all(type(v) in (int, float) and math.isfinite(v) for v in offset)
            for offset in pivots.values()
        ):
            raise ValueError("The pivot file must map object names to finite [x, y, z] offsets")
        export(args.source, output, pivots, args.scale, packed=not args.unpacked)
    except (OSError, ValueError, KeyError, struct.error) as error:
        parser.exit(1, f"Export failed: {error}\n")


if __name__ == "__main__":
    main()
