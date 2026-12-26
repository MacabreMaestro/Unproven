"""Makes project/scenes/world/human_model.gd, the shape of the people of the game, from a .blend.

    python tools/import_body.py "path/to/Zombie_Player.blend"

No Blender is needed: the .blend is read as it is (Blender 4.x / 5.x, uncompressed). Three of its
objects are used, each with its Mirror modifier applied (along x):

- "Human": the body. Its faces become the model's triangles, flat as they are.
- "Human.002": the hair, painted as hair.
- "Human.001": the shorts, worn over the body. They aren't kept as faces: the body's own faces
  under them (between their waistband and hems) are painted as cloth instead.

Everything is scaled so that the body is 1.7 m tall, turned to Godot's axes (y up, facing -z), and
points shared by faces are welded. Anything else in the file (a backpack, sandals) is left out.
"""
import re
import struct
import sys

HEIGHT = 1.7
BODY, HAIR, SHORTS = "Human", "Human.002", "Human.001"
HEM_ABOVE = 0.03       # metres: the hems are this far above the shorts' lowest point (a clean line)
OUT = "project/scenes/world/human_model.gd"


# ------------------------------------------------------------------ reading the .blend

class Blend:
    def __init__(self, path):
        self.d = open(path, "rb").read()
        if self.d[:7] != b"BLENDER":
            sys.exit("not an uncompressed .blend (save it without compression)")
        pos = int(self.d[7:9])   # header size
        self.blocks = []
        while pos < len(self.d):
            code = self.d[pos:pos + 4].rstrip(b"\0").decode("latin1")
            sdna, = struct.unpack_from("<i", self.d, pos + 4)
            old, length, count = struct.unpack_from("<Qqq", self.d, pos + 8)
            self.blocks.append((code, sdna, old, length, count, pos + 32))
            pos += 32 + length
            if code == "ENDB":
                break
        self._read_dna()
        # Old pointers are only unique within an ID and the data blocks after it.
        self.scopes = {}
        current = None
        for i, b in enumerate(self.blocks):
            if b[0] != "DATA":
                current = i
                self.scopes[i] = {}
            if current is not None:
                self.scopes[current].setdefault(b[2], b)

    def _read_dna(self):
        d = self.d
        block = next(b for b in self.blocks if b[0] == "DNA1")
        p = base = block[5]
        p += 4   # SDNA

        def names(tag):
            nonlocal p
            assert d[p:p + 4] == tag
            p += 4
            n, = struct.unpack_from("<i", d, p)
            p += 4
            out = []
            for _ in range(n):
                end = d.index(b"\0", p)
                out.append(d[p:end].decode())
                p = end + 1
            p = base + ((p - base + 3) & ~3)
            return out

        field_names = names(b"NAME")
        types = names(b"TYPE")
        p += 4   # TLEN
        lengths = struct.unpack_from("<%dh" % len(types), d, p)
        p += 2 * len(types)
        p = base + ((p - base + 3) & ~3)
        p += 4   # STRC
        n, = struct.unpack_from("<i", d, p)
        p += 4
        self.structs = []
        for _ in range(n):
            t, c = struct.unpack_from("<hh", d, p)
            p += 4
            fields = []
            for _ in range(c):
                a, b = struct.unpack_from("<hh", d, p)
                p += 4
                fields.append((types[a], field_names[b]))
            self.structs.append((types[t], fields))
        self.size_of = dict(zip(types, lengths))
        self.layout = {}
        for name, fields in self.structs:
            offset = 0
            out = {}
            for t, n in fields:
                count = 1
                for a in re.findall(r"\[(\d+)\]", n):
                    count *= int(a)
                pointer = n.startswith("*") or n.startswith("(*")
                size = 8 if pointer else self.size_of[t]
                out[re.sub(r"\[.*", "", n).lstrip("*")] = (offset, "ptr" if pointer else t, count)
                offset += size * count
            self.layout[name] = out

    FORMATS = {"int": "i", "float": "f", "short": "h", "char": "b", "int8_t": "b", "ptr": "Q", "int64_t": "q"}

    def get(self, pos, struct_name, field):
        offset, kind, count = self.layout[struct_name][field]
        if kind not in self.FORMATS:
            return pos + offset
        value = struct.unpack_from("<%d%s" % (count, self.FORMATS[kind]), self.d, pos + offset)
        return value[0] if count == 1 else value

    def id_name(self, pos, struct_name):
        at = self.get(pos, struct_name, "id") + self.layout["ID"]["name"][0]
        return self.d[at + 2:at + 66].split(b"\0")[0].decode()

    def meshes(self):
        """{mesh pointer: (vertices, faces)}"""
        out = {}
        for i, b in enumerate(self.blocks):
            if b[0] != "ME":
                continue
            scope = self.scopes[i]
            p = b[5]
            vertex_count = self.get(p, "Mesh", "totvert")
            face_count = self.get(p, "Mesh", "totpoly")
            corner_count = self.get(p, "Mesh", "totloop")
            offsets_block = scope[self.get(p, "Mesh", "poly_offset_indices")]
            offsets = struct.unpack_from("<%di" % (face_count + 1), self.d, offsets_block[5])
            storage = self.get(p, "Mesh", "attribute_storage")
            first = scope[self.get(storage, "AttributeStorage", "dna_attributes")]
            arrays = {}
            for k in range(self.get(storage, "AttributeStorage", "dna_attributes_num")):
                q = first[5] + k * self.size_of["Attribute"]
                name_block = scope[self.get(q, "Attribute", "name")]
                name = self.d[name_block[5]:self.d.index(b"\0", name_block[5])].decode()
                array = scope.get(self.get(q, "Attribute", "data"))
                if array:
                    data = scope.get(self.get(array[5], "AttributeArray", "data"))
                    if data:
                        arrays[name] = data[5]
            vertices = [struct.unpack_from("<3f", self.d, arrays["position"] + 12 * k) for k in range(vertex_count)]
            corners = struct.unpack_from("<%di" % corner_count, self.d, arrays[".corner_vert"])
            faces = [list(corners[offsets[k]:offsets[k + 1]]) for k in range(face_count)]
            out[b[2]] = (vertices, faces)
        return out

    def objects(self):
        """{name: (location, scale, mesh pointer, mirrored, rotation)}"""
        out = {}
        for b in self.blocks:
            if b[0] != "OB":
                continue
            p = b[5]
            mirrored = False
            link = struct.unpack_from("<Q", self.d, self.get(p, "Object", "modifiers"))[0]
            scope = next(s for s in self.scopes.values() if s.get(b[2]) is b)
            while link:
                modifier = scope[link]
                if self.structs[modifier[1]][0] == "MirrorModifierData":
                    mirrored = mirrored or self.get(modifier[5], "MirrorModifierData", "axis") == 0
                link = self.get(modifier[5], "ModifierData", "next")
            rotation = self.get(p, "Object", "rot")
            out[self.id_name(p, "Object")] = (self.get(p, "Object", "loc"), self.get(p, "Object", "size"), self.get(p, "Object", "data"), mirrored, rotation)
        return out


# ------------------------------------------------------------------ making the model

def triangles_of(blend, name, scale):
    """The object's faces as triangles in Godot's frame (y up, -z forward), mirror applied."""
    location, size, mesh, mirrored, rotation = blend.objects()[name]
    if any(abs(r) > 1e-6 for r in rotation):
        sys.exit("object %s is rotated: apply its rotation in Blender first" % name)
    vertices, faces = blend.meshes()[mesh]
    placed = [tuple(v[k] * size[k] + location[k] for k in range(3)) for v in vertices]
    out = []
    for face in faces:
        for flip in ((1.0, -1.0) if mirrored else (1.0,)):
            points = [(placed[i][0] * flip, placed[i][1], placed[i][2]) for i in face]
            if flip < 0:
                points.reverse()
            # Blender: z up, facing -y. Godot: y up, facing -z (so Blender's y is Godot's z).
            g = [(p[0] * scale, p[2] * scale, p[1] * scale) for p in points]
            for k in range(1, len(g) - 1):
                out.append((g[0], g[k + 1], g[k]))   # clockwise seen from outside, as Godot draws front faces
    return out


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    blend = Blend(sys.argv[1])
    objects = blend.objects()
    for name in (BODY, HAIR, SHORTS):
        if name not in objects:
            sys.exit("no object called %s in the file" % name)
    body_vertices = blend.meshes()[objects[BODY][2]][0]
    top = max(v[2] * objects[BODY][1][2] + objects[BODY][0][2] for v in body_vertices)
    scale = HEIGHT / top
    body = triangles_of(blend, BODY, scale)
    hair = triangles_of(blend, HAIR, scale)
    shorts = triangles_of(blend, SHORTS, scale)

    points, index = [], {}

    def weld(p):
        key = tuple(round(c, 4) for c in p)
        if key not in index:
            index[key] = len(points)
            points.append(key)
        return index[key]

    # Under the shorts: between their waistband and their hems (the hands are higher, held out).
    low = min(p[1] for t in shorts for p in t) + HEM_ABOVE
    high = max(p[1] for t in shorts for p in t)
    triangles, paint = [], []
    for t in body:
        worn = low < sum(p[1] for p in t) / 3.0 < high
        triangles.append([weld(p) for p in t])
        paint.append(1 if worn else 0)
    for t in hair:
        triangles.append([weld(p) for p in t])
        paint.append(2)

    def numbers(values, per_line):
        lines = []
        for k in range(0, len(values), per_line):
            lines.append("\t" + ", ".join(values[k:k + per_line]) + ",")
        return "\n".join(lines)

    with open(OUT, "w", newline="\n") as f:
        f.write("extends RefCounted\n")
        f.write("## The shape of a person, 1.7 m tall, facing -z, feet at the origin: made by tools/import_body.py\n")
        f.write("## from a .blend (do not edit it by hand). HumanBody skins it to its skeleton.\n\n")
        f.write("## Points, three numbers each (x, y, z).\n")
        f.write("const POINTS: Array[float] = [\n%s\n]\n\n" % numbers(["%.4f" % c for p in points for c in p], 12))
        f.write("## Triangles, three points each, clockwise seen from outside (Godot's front faces).\n")
        f.write("const TRIANGLES: Array[int] = [\n%s\n]\n\n" % numbers([str(i) for t in triangles for i in t], 24))
        f.write("## For each triangle: 0 skin, 1 underwear, 2 hair.\n")
        f.write("const PAINT: Array[int] = [\n%s\n]\n" % numbers([str(v) for v in paint], 48))
    print("%s: %d points, %d triangles (%d underwear, %d hair)" % (OUT, len(points), len(triangles), paint.count(1), paint.count(2)))


main()
