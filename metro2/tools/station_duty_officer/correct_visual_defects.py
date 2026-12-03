"""TZ73.2 source-mesh corrections. No Godot import, rendering or export.

Retain the authored rig, animation channels and source textures. Work in bind
space (inverseBindMatrices), never in the animated default node transforms.
"""
from pathlib import Path
import copy
import hashlib
import json
import struct
import subprocess
import argparse
import numpy as np

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "assets/passengers"
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}
DTYPE = {5126: "<f4", 5123: "<u2", 5125: "<u4", 5121: "u1"}
SOURCE_REF = None


def normals(points, faces):
    faces = np.asarray(faces, dtype=int).reshape(-1, 3)
    out = np.zeros_like(points)
    n = np.cross(points[faces[:, 1]]-points[faces[:, 0]], points[faces[:, 2]]-points[faces[:, 0]])
    for column in range(3): np.add.at(out, faces[:, column], n)
    return out / np.maximum(np.linalg.norm(out, axis=1)[:, None], 1e-8)


class Model:
    def __init__(self, path):
        self.path = path
        data = (subprocess.check_output(["git", "show", SOURCE_REF + ":" + str(path.relative_to(ROOT.parent))], cwd=ROOT.parent)
                if SOURCE_REF else path.read_bytes())
        length = struct.unpack_from("<I", data, 12)[0]
        self.g = json.loads(data[20:20 + length])
        self.b = bytearray(data[28 + length:])
        self.primitives = self.g["meshes"][0]["primitives"]
        skin = self.g["skins"][0]
        self.bones = {self.g["nodes"][n]["name"]: i for i, n in enumerate(skin["joints"])}
        self.inverse = self.read(skin["inverseBindMatrices"]).reshape(-1, 4, 4).transpose(0, 2, 1)
        self.bind = np.linalg.inv(self.inverse)

    def read(self, i):
        a = self.g["accessors"][i]
        if "bufferView" not in a:
            data=np.zeros((a["count"],WIDTH[a["type"]]),dtype=DTYPE[a["componentType"]])
        else:
            v = self.g["bufferViews"][a["bufferView"]]
            data=np.frombuffer(self.b, dtype=DTYPE[a["componentType"]],
                             count=a["count"] * WIDTH[a["type"]],
                             offset=v.get("byteOffset", 0) + a.get("byteOffset", 0)).reshape(a["count"], -1).copy()
        if "sparse" in a:
            s=a["sparse"];iv=self.g["bufferViews"][s["indices"]["bufferView"]];vv=self.g["bufferViews"][s["values"]["bufferView"]]
            ids=np.frombuffer(self.b,dtype=DTYPE[s["indices"]["componentType"]],count=s["count"],offset=iv.get("byteOffset",0))
            values=np.frombuffer(self.b,dtype=DTYPE[a["componentType"]],count=s["count"]*WIDTH[a["type"]],offset=vv.get("byteOffset",0)).reshape(-1,WIDTH[a["type"]])
            data[ids]=values
        return data

    def morph(self, data):
        data=np.asarray(data,dtype="<f4")
        ids=np.flatnonzero(np.any(np.abs(data)>1e-8,axis=1)).astype("<u4")
        if len(ids)==0: return self.add(data,"VEC3")
        sparse={"count":len(ids)}
        for key,values in (("indices",ids),("values",data[ids])):
            self.b.extend(b"\0"*(-len(self.b)%4));view=len(self.g["bufferViews"])
            self.g["bufferViews"].append({"buffer":0,"byteOffset":len(self.b),"byteLength":values.nbytes})
            self.b.extend(values.tobytes());sparse[key]={"bufferView":view}
        sparse["indices"]["componentType"]=5125
        self.g["accessors"].append({"componentType":5126,"count":len(data),"type":"VEC3","min":data.min(0).tolist(),"max":data.max(0).tolist(),"sparse":sparse})
        return len(self.g["accessors"])-1

    def add(self, data, kind, component=5126):
        data = np.asarray(data, dtype=DTYPE[component])
        self.b.extend(b"\0" * (-len(self.b) % 4))
        view = len(self.g["bufferViews"])
        self.g["bufferViews"].append({"buffer": 0, "byteOffset": len(self.b), "byteLength": data.nbytes})
        self.b.extend(data.tobytes())
        a = {"bufferView": view, "componentType": component, "count": len(data), "type": kind}
        if kind == "VEC3":
            a.update(min=data.min(0).tolist(), max=data.max(0).tolist())
        self.g["accessors"].append(a)
        return len(self.g["accessors"]) - 1

    def material(self, name):
        return next(i for i, m in enumerate(self.g["materials"]) if m.get("name") == name)

    def local(self, points, bone):
        return (self.inverse[self.bones[bone]] @ np.c_[points, np.ones(len(points))].T).T[:, :3]

    def global_points(self, points, bone):
        return (self.bind[self.bones[bone]] @ np.c_[points, np.ones(len(points))].T).T[:, :3]

    def surface(self, points, faces, mat, bone, weights=None):
        points = np.asarray(points, dtype=float)
        faces = np.asarray(faces, dtype=int).reshape(-1, 3)
        normal = np.zeros_like(points)
        for tri in faces:
            a, b, c = points[tri]
            n = np.cross(b - a, c - a)
            normal[tri] += n
        normal /= np.maximum(np.linalg.norm(normal, axis=1)[:, None], 1e-8)
        if weights is None:
            joint = np.zeros((len(points), 4), dtype=np.uint16)
            joint[:, 0] = self.bones[bone]
            weight = np.zeros((len(points), 4)); weight[:, 0] = 1
        else:
            joint, weight = weights
        return {"attributes": {"POSITION": self.add(points, "VEC3"), "NORMAL": self.add(normal, "VEC3"),
                               "JOINTS_0": self.add(joint, "VEC4", 5123), "WEIGHTS_0": self.add(weight, "VEC4")},
                "indices": self.add(faces.reshape(-1, 1), "SCALAR", 5125), "material": mat}

    def save(self):
        # A small ankle or accessory surface must not carry a complete second
        # 18k-vertex body array. Compact identical attribute groups together so
        # shared surfaces remain shared, including their reversible morphs.
        for mesh in self.g["meshes"]:
            groups = {}
            for p in mesh["primitives"]:
                key = (tuple(sorted(p["attributes"].items())),
                       tuple(tuple(sorted(t.items())) for t in p.get("targets", [])))
                groups.setdefault(key, []).append(p)
            for group in groups.values():
                used = np.unique(np.concatenate([self.read(p["indices"]).astype(int).ravel() for p in group]))
                attrs = {}
                for key, index in group[0]["attributes"].items():
                    a = self.g["accessors"][index]
                    attrs[key] = self.add(self.read(index)[used], a["type"], a["componentType"])
                targets = []
                for target in group[0].get("targets", []):
                    targets.append({key: self.morph(self.read(index)[used])
                                    for key, index in target.items()})
                for p in group:
                    p["indices"] = self.add(np.searchsorted(used,self.read(p["indices"]).astype(int)).reshape(-1,1),"SCALAR",5125)
                    p["attributes"] = dict(attrs)
                    if targets: p["targets"] = copy.deepcopy(targets)
        # Drop orphaned pre-refinement accessors and binary ranges. Keep all
        # original animation samplers, inverse binds and embedded images.
        refs = []
        for mesh in self.g["meshes"]:
            for p in mesh["primitives"]:
                refs.extend((p["attributes"], k) for k in p["attributes"])
                if "indices" in p: refs.append((p, "indices"))
                for target in p.get("targets", []): refs.extend((target, k) for k in target)
        for anim in self.g.get("animations", []):
            for sampler in anim["samplers"]: refs.extend([(sampler, "input"), (sampler, "output")])
        for skin in self.g["skins"]: refs.append((skin, "inverseBindMatrices"))
        used = sorted({obj[key] for obj, key in refs})
        amap = {old: new for new, old in enumerate(used)}
        accessors = [copy.deepcopy(self.g["accessors"][i]) for i in used]
        for obj, key in refs: obj[key] = amap[obj[key]]
        views = {a["bufferView"] for a in accessors if "bufferView" in a}
        for a in accessors:
            if "sparse" in a: views.update(a["sparse"][k]["bufferView"] for k in ("indices","values"))
        views = sorted(views | {im["bufferView"] for im in self.g.get("images", []) if "bufferView" in im})
        vmap = {}; packed = bytearray(); output_views = []
        for i in views:
            v = copy.deepcopy(self.g["bufferViews"][i]); start = v.get("byteOffset", 0)
            packed.extend(b"\0" * (-len(packed) % 4)); vmap[i] = len(output_views)
            v["byteOffset"] = len(packed); packed.extend(self.b[start:start + v["byteLength"]]); output_views.append(v)
        for a in accessors:
            if "bufferView" in a: a["bufferView"] = vmap[a["bufferView"]]
            if "sparse" in a:
                for k in ("indices","values"): a["sparse"][k]["bufferView"]=vmap[a["sparse"][k]["bufferView"]]
        for im in self.g.get("images", []):
            if "bufferView" in im: im["bufferView"] = vmap[im["bufferView"]]
        self.g["accessors"] = accessors; self.g["bufferViews"] = output_views
        packed.extend(b"\0" * (-len(packed) % 4)); self.g["buffers"][0]["byteLength"] = len(packed)
        self.g["asset"]["generator"] = "Minsk metro TZ73.2 targeted mesh correction"
        encoded = json.dumps(self.g, separators=(",", ":")).encode(); encoded += b" " * (-len(encoded) % 4)
        data = struct.pack("<III", 0x46546C67, 2, 28 + len(encoded) + len(packed))
        data += struct.pack("<II", len(encoded), 0x4E4F534A) + encoded
        data += struct.pack("<II", len(packed), 0x004E4942) + packed
        self.path.write_bytes(data)
        return hashlib.sha256(data).hexdigest()


def curled_hand(m, positions, joints, weights, mode):
    """Existing hand topology; no fabricated finger skeleton or new hand mesh."""
    bone = "RightHand"; ji = m.bones[bone]
    local = m.local(positions, bone)
    mask = ((joints == ji) * weights).sum(1) > .6
    y = local[:, 1].copy(); x = local[:, 0].copy()
    fingers = mask & (y > .049) & (x > -.027)
    t = np.clip((y[fingers] - .049) / .077, 0, 1)
    if mode == "disc":
        angle = t * 2.65
        local[fingers, 1] = .049 + .023 * np.sin(angle)
        local[fingers, 2] = -.016 + .023 * np.cos(angle)
    else:
        # Curl around the right edge/back of a 68 mm phone. Keep the fingertip
        # on the housing, with no slide through its 11 mm thickness.
        angle = t * 1.65
        local[fingers, 0] = .031 + (x[fingers] - .031) * (1 - .68 * t)
        local[fingers, 1] = .049 + .048 * np.sin(angle)
        local[fingers, 2] = -.014 + .010 * np.cos(angle)
    thumb = mask & (x <= -.027) & (y > .018)
    t = np.clip((y[thumb] - .018) / .058, 0, 1)
    local[thumb, 0] += .029 * t
    local[thumb, 1] = .027 + (y[thumb] - .027) * .68
    local[thumb, 2] = local[thumb, 2] * (1 - t) + (-.027 if mode == "disc" else -.023) * t
    result = positions.copy()
    result[mask] = m.global_points(local[mask], bone)
    return result


def correct_sweater(path):
    m = Model(path)
    if m.g.get("extras", {}).get("tz73_2"): return
    p = m.primitives[0]; a = p["attributes"]
    position = m.read(a["POSITION"]); joints = m.read(a["JOINTS_0"]).astype(int); weights = m.read(a["WEIGHTS_0"])
    cloth = next(p for p in m.primitives if "sweater" in m.g["materials"][p["material"]].get("name", "").lower())
    vertices = np.unique(m.read(cloth["indices"]).astype(int))
    # Blend each sleeve over the actual shoulder/upper-arm joint rather than
    # carrying a rigid shoulder cap along with the forearm.
    for side in ("Right", "Left"):
        shoulder = m.bind[m.bones[side + "Arm"]][:3, 3]
        elbow = m.bind[m.bones[side + "ForeArm"]][:3, 3]
        axis = elbow - shoulder; length = np.linalg.norm(axis); axis /= length
        rel = position[vertices] - shoulder
        along = rel @ axis; radial = rel - along[:, None] * axis
        region = (along > -.045) & (along < length * .50) & (np.linalg.norm(radial, axis=1) < .105)
        ids = vertices[region]; t = np.clip((along[region] + .04) / .15, 0, 1); t = t * t * (3 - 2 * t)
        joints[ids] = [m.bones[side + "Shoulder"], m.bones[side + "Arm"], 0, 0]
        weights[ids] = np.c_[1 - t, t, np.zeros((len(ids), 2))]
        # Restrained radial correction removes the inflated shoulder silhouette.
        radial_scale = 1 - .055 * np.exp(-((along[region] - .015) / .065) ** 2)
        position[ids] = shoulder + along[region, None] * axis + radial[region] * radial_scale[:, None]
    phone = curled_hand(m, position, joints, weights, "phone")
    pos_id = m.add(position, "VEC3"); j_id = m.add(joints, "VEC4", 5123); w_id = m.add(weights, "VEC4")
    morph = m.morph(phone - position)
    all_faces = np.concatenate([m.read(p["indices"]).astype(int).reshape(-1,3) for p in m.primitives])
    normal = normals(position, all_faces); phone_normal = normals(phone, all_faces)
    normal_id = m.add(normal,"VEC3"); morph_normal = m.morph(phone_normal-normal)
    for p in m.primitives:
        p["attributes"].update(POSITION=pos_id, NORMAL=normal_id, JOINTS_0=j_id, WEIGHTS_0=w_id)
        p["targets"] = [{"POSITION": morph,"NORMAL":morph_normal}]
    m.g["meshes"][0].update(weights=[0.0], extras={"targetNames": ["PhoneGrip"]})
    m.g.setdefault("extras", {})["tz73_2"] = "Shoulder sleeve weights and reversible PhoneGrip morph; original textures and clips retained."
    return m.save()


def correct_officer():
    m = Model(ASSETS / "station_duty_officer/station_duty_officer.glb")
    if m.g.get("extras", {}).get("tz73_2"): return
    source = Model(ASSETS / "woman-skirt.glb")
    original = list(m.primitives)
    a = original[0]["attributes"]
    position = m.read(a["POSITION"]); joints = m.read(a["JOINTS_0"]).astype(int); weights = m.read(a["WEIGHTS_0"])
    # Start from the untouched source hand, not the earlier radial contraction.
    src_pos = source.read(source.primitives[0]["attributes"]["POSITION"])
    hand = ((joints == m.bones["RightHand"]) * weights).sum(1) > .6
    position[hand] = src_pos[hand]
    position = curled_hand(m, position, joints, weights, "disc")
    # Shape the existing garment itself: a fitted waist and shallow jacket hem
    # distinguish it from the skirt without adding a second clothing shell.
    garment_ids = np.unique(m.read(original[6]["indices"]).astype(int))
    body = garment_ids[np.abs(position[garment_ids, 0]) < .19]
    waist = np.exp(-((position[body, 1] - 1.015) / .075) ** 2)
    hem = np.exp(-((position[body, 1] - .895) / .012) ** 2)
    position[body, 0] *= 1 - .025 * waist + .018 * hem
    position[body, 2] += np.sign(position[body, 2]) * (.0018 * hem)
    new_pos = m.add(position, "VEC3")
    body_faces = np.concatenate([m.read(p["indices"]).astype(int).reshape(-1,3) for p in original[:9]])
    normal_id = m.add(normals(position,body_faces),"VEC3")
    navy = m.material("Uniform navy wool"); white = m.material("White shirt cotton")
    red = m.material("Red piping and pilotka"); brass = m.material("Brass buttons and insignia")
    black = m.material("Black leather pumps")
    m.g["materials"].append({"name": "Duty continuous leg skin", "pbrMetallicRoughness": {
        "baseColorFactor": [.64, .405, .305, 1], "roughnessFactor": .76, "metallicFactor": 0}})
    leg_mat = len(m.g["materials"]) - 1
    output = []
    # The former stockings reused shoe UVs with the Skin texture. Split all leg
    # triangles into one continuous skin surface so neither labels nor red/grey
    # bands survive. Face/hands retain their original detailed skin texture.
    for index in range(9):
        if index == 4: continue
        p = copy.deepcopy(original[index]); p["attributes"].update(POSITION=new_pos,NORMAL=normal_id)
        if index == 0:
            tri = m.read(p["indices"]).astype(int).reshape(-1, 3)
            legs = position[tri].mean(1)[:, 1] < .58
            for select, mat in ((~legs, p["material"]), (legs, leg_mat)):
                q = copy.deepcopy(p); q["indices"] = m.add(tri[select].reshape(-1, 1), "SCALAR", 5125); q["material"] = mat; output.append(q)
        elif index == 5:
            p["material"] = leg_mat; output.append(p)
        else: output.append(p)

    # Replace the bulky source footwear with a fitted pump shell, low stable
    # heel and thin sole. The ankle opening is a real open contour, not a boot.
    for side, sign in (("Right", -1), ("Left", 1)):
        centre = sign * .162
        rings = [(-.030, .029, .040, .101), (.000, .038, .034, .110),
                 (.045, .040, .028, .063), (.103, .041, .018, .052),
                 (.158, .031, .015, .044), (.183, .016, .015, .033), (.188, .002, .017, .024)]
        points = []; count = 20
        for z, width, bottom, top in rings:
            for i in range(count):
                angle = 2 * np.pi * i / count
                points.append([centre + width * np.cos(angle), bottom + (top - bottom) * (.5 + .5 * np.sin(angle)), z])
        faces = []
        for j in range(len(rings) - 1):
            for i in range(count):
                a = j * count + i; b = j * count + (i + 1) % count; c = a + count; d = b + count
                # Remove the upper rear saddle to expose the instep. Side and
                # heel counters remain, as on the supplied uniform photograph.
                if j < 2 and 2 <= i <= 7: continue
                faces.extend([(a, c, b), (b, c, d)])
        for i in range(1, count - 1):
            faces.extend([(0, i, i + 1), ((len(rings)-1)*count, (len(rings)-1)*count+i+1, (len(rings)-1)*count+i)])
        faces=[(a,c,b) for a,b,c in faces]
        output.append(m.surface(points, faces, black, side + "Foot"))
        # Anatomical ankle/instep uses the original authored surface with its
        # correct leg weights, narrowed below the ankle into a natural foot.
        shoe = source.primitives[4]; tri = source.read(shoe["indices"]).astype(int).reshape(-1, 3)
        mask = src_pos[tri].mean(1)[:, 0] * sign > 0
        ids = np.unique(tri[mask]); foot = src_pos.copy()
        low = np.clip((.14 - foot[ids, 1]) / .10, 0, 1)
        foot[ids, 0] = centre + (foot[ids, 0] - centre) * (1 - .32 * low)
        foot[ids, 1] = np.maximum(foot[ids, 1], .026)
        inside = ids[(foot[ids, 1] < .135) & (foot[ids, 2] > .04)]
        width = .023 + .006 * np.sin(np.pi * np.clip(foot[inside, 2] / .18, 0, 1))
        foot[inside, 0] = centre + np.clip(foot[inside, 0] - centre, -width, width)
        foot[inside, 1] = np.minimum(foot[inside, 1], .037 + .025 * np.clip((.11-foot[inside, 2])/.08, 0, 1))
        foot[inside, 2] = np.minimum(foot[inside, 2], .177)
        q = copy.deepcopy(shoe); q["attributes"]["POSITION"] = m.add(foot, "VEC3"); q["material"] = leg_mat
        q["attributes"]["NORMAL"]=m.add(normals(foot,tri[mask]),"VEC3")
        q["indices"] = m.add(tri[mask].reshape(-1, 1), "SCALAR", 5125); output.append(q)
        # Low block heel and thin front sole, both bound to the existing foot.
        for z0, z1, width, y0, y1 in [(-.029, .020, .025, 0, .043), (.032, .180, .031, .004, .017)]:
            pts = [[centre+x, y, z] for y in (y0, y1) for z in (z0, z1) for x in (-width, width)]
            faces = [(0,2,1),(1,2,3),(4,5,6),(5,7,6),(0,1,4),(1,5,4),(2,6,3),(3,6,7),(0,4,2),(2,4,6),(1,3,5),(3,7,5)]
            output.append(m.surface(pts, [(a,c,b) for a,b,c in faces], black, side + "Foot"))

    # Rebuild small uniform details against the actual garment surface. The
    # previous hardcoded trim was rigidly attached to the wrong shoulder.
    garment = original[6]
    cloth_ids = np.unique(m.read(garment["indices"]).astype(int)); cloth = position[cloth_ids]
    def front(x, y, lift=.003):
        distance = ((cloth[:, 0]-x)/.025)**2 + ((cloth[:, 1]-y)/.025)**2
        ids = np.argsort(distance)[:12]
        z = np.percentile(cloth[ids, 2], 85)
        return [x, y, float(z)+lift]
    def patch(xys, mat, lift=.003):
        pts = [front(x,y,lift) for x,y in xys]
        faces=[(0,i,i+1) for i in range(1,len(pts)-1)]
        if np.cross(np.array(pts[1])-pts[0],np.array(pts[2])-pts[0])[2]<0: faces=[(a,c,b) for a,b,c in faces]
        return m.surface(pts, faces, mat, "Spine2")
    output.append(patch([(-.040,1.346),(.040,1.346),(.028,1.223),(-.028,1.223)],white))
    for s in (-1,1):
        # Folded lapel has a supported edge and a separate collar, rather than
        # disconnected long white triangles.
        output.append(patch([(s*.035,1.344),(s*.075,1.312),(s*.090,1.278),(s*.026,1.188),(s*.016,1.248)],navy,.006))
        output.append(patch([(s*.025,1.346),(s*.060,1.337),(s*.040,1.300),(s*.010,1.320)],white,.008))
        # Red pocket welt is thin fabric lying on the jacket, not a round rod.
        output.append(patch([(s*.066,.982),(s*.131,.992),(s*.131,.989),(s*.066,.979)],red,.002))
    output.append(patch([(-.010,1.323),(.010,1.323),(.014,1.238),(0,1.217),(-.014,1.238)],navy,.011))
    # Existing detailed buttons are retained, but bound to the torso.
    for i in range(9,13):
        p=copy.deepcopy(original[i]);points=m.read(p["attributes"]["POSITION"])
        centre=points.mean(0);points=centre+(points-centre)*np.array([1.15,1.15,1.3])
        output.append(m.surface(points,m.read(p["indices"]).astype(int).reshape(-1,3),brass,"Spine2"))
    for side, sign in (("Right",-1),("Left",1)):
        bone = side+"Shoulder"
        # Fit epaulettes to the actual top of each shoulder. Continuous local
        # shoulder weights keep them on the jacket during arm motion.
        xys = [(sign*.075,1.325),(sign*.166,1.307),(sign*.164,1.302),(sign*.075,1.320)]
        pts = []
        for x,y in xys:
            near = cloth[(abs(cloth[:,0]-x)<.025)&(abs(cloth[:,1]-y)<.04)]
            z = float(np.median(near[:,2])) if len(near) else .045
            pts.append([x,y+.018,z])
        output.append(m.surface(pts,[(0,1,2),(0,2,3)],navy,bone))
        # A fine brass stitched edge shares the shoulder binding.
        edge = np.array(pts); edge[:,1]+=.0008; edge[2:]=edge[:2]+np.array([0,.0015,0])
        output.append(m.surface(edge,[(0,1,2),(1,3,2)],brass,bone))

    # Tailored pilotka: flattened side walls, raised fore/aft ends and recessed
    # centre fold; no cylindrical cap or floating gold loop.
    count=48; pts=[]
    for level in range(4):
        for i in range(count):
            a=2*np.pi*i/count; x=np.cos(a); z=np.sin(a)
            width=[.069,.071,.061,.010][level]; depth=[.085,.087,.078,.073][level]
            y=[1.552,1.580,1.624,1.613][level]+(.015*abs(z) if level>=2 else .003*z)
            pts.append([x*width,y,z*depth-.007])
    faces=[]
    for row in range(3):
        for i in range(count):
            a=row*count+i;b=row*count+(i+1)%count;c=a+count;d=b+count
            faces.extend([(a,b,c),(b,d,c)])
    for i in range(1,count-1): faces.append((3*count,3*count+i,3*count+i+1))
    output.append(m.surface(pts,[(a,c,b) for a,b,c in faces],red,"Head"))
    # Only the crown beneath the pilotka is flattened a few millimetres. Hair
    # outside the opening, the fringe and ponytail retain the source style.
    for p in output:
        if m.g["materials"][p["material"]].get("name") == "Hair":
            hair=m.read(p["attributes"]["POSITION"])
            covered=(np.abs(hair[:,0])<.062)&(np.abs(hair[:,2]+.007)<.077)&(hair[:,1]>1.55)
            hair[covered,1]=np.minimum(hair[covered,1],1.604)
            p["attributes"]["POSITION"]=m.add(hair,"VEC3")
    trim=[]
    for offset in (0,.0014):
        for i in range(count):
            a=2*np.pi*i/count;trim.append([.0715*np.cos(a),1.580+.003*np.sin(a)+offset,.0875*np.sin(a)-.007])
    faces=[]
    for i in range(count):
        j=(i+1)%count;faces.extend([(i,j,count+i),(j,count+j,count+i)])
    output.append(m.surface(trim,[(a,c,b) for a,b,c in faces],brass,"Head"))
    # Preserve the white enamel/black centre. Rotate the whole existing prop
    # about the actual grip so its handle crosses the curled fingers.
    for i in range(27,31):
        p=copy.deepcopy(original[i]); local=m.local(m.read(p["attributes"]["POSITION"]),"RightHand")
        x=local[:,0].copy(); y=local[:,1].copy()
        local[:,0]=y-.0925;local[:,1]=.068-x
        points=m.global_points(local,"RightHand")
        faces=m.read(p["indices"]).astype(int).reshape(-1,3)
        output.append(m.surface(points,faces,p["material"],"RightHand"))
    m.g["meshes"][0]["primitives"]=output
    m.g.setdefault("extras",{})["tz73_2"]="Continuous leg skin, fitted pumps, shoulder-bound uniform details, folded pilotka, transverse signal grip."
    digest=m.save()
    profile_path=m.path.with_name("model.json");profile=json.loads(profile_path.read_text())
    profile["model_sha256"]=digest
    profile["uniform"]="Fitted source garment with shaped waist/hem, supported lapels and collar, shoulder-bound epaulettes, folded head-bound pilotka, continuous leg skin and fitted low-heel pumps."
    profile["tz73_2"]={"bind_space": "inverseBindMatrices", "leg_skin": "Dedicated continuous untextured skin, no shoe UV reuse", "footwear": "Fitted pump shell, thin sole, 43 mm stable heel", "grip": "Source fingers curled around transverse hand-bound handle", "validation": "Owner visual review required; no runtime testing"}
    profile_path.write_text(json.dumps(profile,ensure_ascii=False,indent=2)+"\n")
    return digest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-ref", help="Rebuild reproducibly from an existing saved Git source commit")
    SOURCE_REF = parser.parse_args().source_ref
    print("officer",correct_officer())
    for name in ("woman-suit.glb","woman-suit-low.glb"):
        print(name,correct_sweater(ASSETS/name))
    manifest_path=ASSETS/"manifest.json"
    manifest=json.loads(manifest_path.read_text())
    for model in manifest["models"]:
        if model["file"] in ("woman-suit.glb","woman-suit-low.glb"):
            model["bytes"]=(ASSETS/model["file"]).stat().st_size
    manifest_path.write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n")
