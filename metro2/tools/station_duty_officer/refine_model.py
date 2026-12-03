"""Refine the existing TZ68 derivative without replacing its source rig.

No Godot scene, renderer or export is run.  The script repairs the generated
garment/accessory surfaces in GLB space and retains every original animation.
"""
from pathlib import Path
import copy
import hashlib
import json
import struct

import numpy as np

ROOT = Path(__file__).resolve().parents[2]
MODEL = ROOT / "assets/passengers/station_duty_officer/station_duty_officer.glb"
SOURCE = ROOT / "assets/passengers/woman-skirt.glb"
PROFILE = MODEL.with_name("model.json")
TYPES = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
DTYPES = {5126: "<f4", 5123: "<u2", 5125: "<u4", 5121: "u1"}


def unpack(path):
    raw = path.read_bytes()
    json_length = struct.unpack_from("<I", raw, 12)[0]
    return raw, json.loads(raw[20 : 20 + json_length]), bytearray(raw[28 + json_length :])


raw, gltf, binary = unpack(MODEL)
_, source, source_binary = unpack(SOURCE)
if gltf.get("asset", {}).get("generator") == "Minsk metro TZ73 duty officer refinement":
    print(MODEL, "already refined")
    raise SystemExit(0)


def read(document, blob, index):
    accessor = document["accessors"][index]
    view = document["bufferViews"][accessor["bufferView"]]
    offset = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
    count = accessor["count"] * TYPES[accessor["type"]]
    return np.frombuffer(
        blob, dtype=DTYPES[accessor["componentType"]], count=count, offset=offset
    ).reshape(accessor["count"], -1).copy()


def add(values, kind, component=5126):
    values = np.asarray(values, dtype=DTYPES[component])
    binary.extend(b"\0" * (-len(binary) % 4))
    view = len(gltf["bufferViews"])
    gltf["bufferViews"].append(
        {"buffer": 0, "byteOffset": len(binary), "byteLength": values.nbytes}
    )
    binary.extend(values.tobytes())
    accessor = {
        "bufferView": view,
        "componentType": component,
        "count": len(values),
        "type": kind,
    }
    if kind == "VEC3" and len(values):
        accessor.update(min=values.min(0).tolist(), max=values.max(0).tolist())
    gltf["accessors"].append(accessor)
    return len(gltf["accessors"]) - 1


def rotation(q):
    x, y, z, w = q
    return np.array(
        [
            [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
        ]
    )


world = {}


def visit(index, parent=np.eye(4)):
    node = gltf["nodes"][index]
    matrix = np.eye(4)
    matrix[:3, :3] = rotation(node.get("rotation", [0, 0, 0, 1]))
    matrix[:3, 3] = node.get("translation", [0, 0, 0])
    world[index] = parent @ matrix
    for child in node.get("children", []):
        visit(child, world[index])


for root in gltf["scenes"][gltf.get("scene", 0)]["nodes"]:
    visit(root)

skin = gltf["skins"][0]
joint_names = [gltf["nodes"][node]["name"] for node in skin["joints"]]
bones = {name: index for index, name in enumerate(joint_names)}
positions = read(gltf, binary, 0)
joints = read(gltf, binary, 3).astype(int)
weights = read(gltf, binary, 4)

# The source has no finger bones.  Form its derivative right-hand geometry into
# one stable closed grip around the 18 mm signal handle instead of pretending
# that an open palm holds the object.  The source passenger remains untouched.
hand_index = bones["RightHand"]
hand_world = world[skin["joints"][hand_index]]
hand_inverse = np.linalg.inv(hand_world)
homogeneous = np.c_[positions, np.ones(len(positions))]
hand_local = (hand_inverse @ homogeneous.T).T[:, :3]
hand_weight = ((joints == hand_index) * weights).sum(1)
finger = (hand_weight > 0.45) & (hand_local[:, 1] > 0.052)
t = np.clip((hand_local[finger, 1] - 0.052) / 0.105, 0, 1)
centre = np.array([0.0, -0.016])
radial = hand_local[finger][:, [0, 2]] - centre
length = np.maximum(np.linalg.norm(radial, axis=1), 1e-6)
target_radius = np.clip(length, 0.011, 0.017)
new_radius = length * (1 - 0.82 * t) + target_radius * (0.82 * t)
hand_local[finger, 0] = centre[0] + radial[:, 0] / length * new_radius
hand_local[finger, 2] = centre[1] + radial[:, 1] / length * new_radius
hand_local[finger, 1] = 0.052 + (hand_local[finger, 1] - 0.052) * (1 - 0.31 * t)
positions[finger] = (hand_world @ np.c_[hand_local[finger], np.ones(finger.sum())].T).T[:, :3]
refined_position = add(positions, "VEC3")


def material(name):
    return next(i for i, item in enumerate(gltf["materials"]) if item.get("name") == name)


navy = material("Uniform navy wool")
white = material("White shirt cotton")
black = material("Black leather pumps")

for item in gltf["materials"]:
    title = item.get("name", "").lower()
    pbr = item.setdefault("pbrMetallicRoughness", {})
    if any(key in title for key in ("wool", "cotton", "pilotka")):
        item["doubleSided"] = True
        pbr["roughnessFactor"] = max(float(pbr.get("roughnessFactor", 0.8)), 0.78)
    if "leather" in title:
        pbr["roughnessFactor"] = 0.52


def rigid(primitive, bone_name):
    count = len(read(gltf, binary, primitive["attributes"]["POSITION"]))
    joint = np.zeros((count, 4), dtype=np.uint16)
    joint[:, 0] = bones[bone_name]
    weight = np.zeros((count, 4), dtype=np.float32)
    weight[:, 0] = 1.0
    primitive["attributes"]["JOINTS_0"] = add(joint, "VEC4", 5123)
    primitive["attributes"]["WEIGHTS_0"] = add(weight, "VEC4")


old = gltf["meshes"][0]["primitives"]
source_shoes = next(
    item
    for mesh in source["meshes"]
    for item in mesh["primitives"]
    if source["materials"][item["material"]].get("name") == "Shoes"
)
shoe_triangles = read(source, source_binary, source_shoes["indices"]).astype(int).reshape(-1, 3)
shoe_centres = positions[shoe_triangles].mean(1)
lower = shoe_centres[:, 1] < 0.125

new_primitives = []
for index, original in enumerate(old):
    if index == 4:
        # Preserve every authored triangle.  The old generator discarded the
        # upper shoe/stocking surface and left a visible gap below both shins.
        for mask, material_index in ((lower, black), (~lower, 0)):
            primitive = copy.deepcopy(original)
            primitive["attributes"]["POSITION"] = refined_position
            primitive["indices"] = add(shoe_triangles[mask].reshape(-1, 1), "SCALAR", 5125)
            primitive["material"] = material_index
            new_primitives.append(primitive)
        continue
    primitive = copy.deepcopy(original)
    if index < 8:
        primitive["attributes"]["POSITION"] = refined_position
    if index == 6:
        # These are genuine source garment triangles, not a shirt insert.
        # Keeping them navy closes the jacket instead of exposing disconnected
        # white triangles with unrelated skin weights.
        primitive["material"] = navy
    if 8 <= index <= 21:
        bone = "Spine2"
        if index in (14, 15):
            bone = "LeftShoulder"
        elif index in (18, 19):
            bone = "RightShoulder"
        rigid(primitive, bone)
    if 22 <= index <= 25:
        cap = read(gltf, binary, primitive["attributes"]["POSITION"])
        cap[:, 0] *= 0.90
        cap[:, 1] = 1.535 + (cap[:, 1] - 1.565) * 0.78
        cap[:, 2] = -0.010 + (cap[:, 2] - 0.002) * 0.80
        primitive["attributes"]["POSITION"] = add(cap, "VEC3")
    new_primitives.append(primitive)

# A compact shirt front is a single torso-bound surface.  It cannot stretch
# into the long white spikes shown by the previous multi-joint triangle patch.
cloth = positions[np.unique(read(source, source_binary, source["meshes"][0]["primitives"][5]["indices"]).astype(int))]


def front(x, y, lift=0.004):
    near = cloth[(np.abs(cloth[:, 1] - y) < 0.025) & (np.abs(cloth[:, 0] - x) < 0.03)]
    z = float(near[:, 2].max()) if len(near) else 0.14
    return [x, y, z + lift]


def rigid_mesh(points, faces, material_index, bone_name):
    points = np.asarray(points, dtype=float)
    faces = np.asarray(faces, dtype=int).reshape(-1, 3)
    normals = np.zeros_like(points)
    for triangle in faces:
        a, b, c = points[triangle]
        normal = np.cross(b - a, c - a)
        for vertex in triangle:
            normals[vertex] += normal
    normals /= np.maximum(np.linalg.norm(normals, axis=1)[:, None], 1e-8)
    joint = np.zeros((len(points), 4), dtype=np.uint16)
    joint[:, 0] = bones[bone_name]
    weight = np.zeros((len(points), 4), dtype=np.float32)
    weight[:, 0] = 1.0
    new_primitives.append(
        {
            "attributes": {
                "POSITION": add(points, "VEC3"),
                "NORMAL": add(normals, "VEC3"),
                "JOINTS_0": add(joint, "VEC4", 5123),
                "WEIGHTS_0": add(weight, "VEC4"),
            },
            "indices": add(faces.reshape(-1, 1), "SCALAR", 5125),
            "material": material_index,
        }
    )


rigid_mesh(
    [front(-0.043, 1.345), front(0.043, 1.345), front(-0.027, 1.215), front(0.027, 1.215)],
    [(0, 1, 2), (1, 3, 2)],
    white,
    "Spine2",
)

gltf["meshes"][0]["primitives"] = new_primitives
gltf["asset"]["generator"] = "Minsk metro TZ73 duty officer refinement"
gltf["buffers"][0]["byteLength"] = len(binary)
encoded = json.dumps(gltf, separators=(",", ":")).encode()
encoded += b" " * (-len(encoded) % 4)
binary.extend(b"\0" * (-len(binary) % 4))
result = (
    struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(encoded) + 8 + len(binary))
    + struct.pack("<II", len(encoded), 0x4E4F534A)
    + encoded
    + struct.pack("<II", len(binary), 0x004E4942)
    + binary
)
MODEL.write_bytes(result)

profile = json.loads(PROFILE.read_text())
profile["model_sha256"] = hashlib.sha256(result).hexdigest()
profile["uniform"] = (
    "Original fitted source garment retained as the uniform silhouette; contiguous lower-leg surfaces, "
    "torso-bound shirt/collar/tie, smaller head-bound pilotka and closed right-hand signal grip."
)
profile["tz73_refinement"] = {
    "lower_legs": "All original shoe/stocking triangles retained; upper surface uses the source skin material.",
    "shirt_and_trim": "Rigid torso/shoulder weighting prevents detached spikes during animation.",
    "pilotka": "Reduced, lowered and attached to Head.",
    "signal_grip": "Right-hand derivative vertices close around the existing 18 mm handle; no fake finger bones.",
    "source_passenger_unchanged": True,
    "visual_validation": "Owner review required; ZERO TESTING.",
}
PROFILE.write_text(json.dumps(profile, ensure_ascii=False, indent=2) + "\n")
print(MODEL, len(result), profile["model_sha256"])
