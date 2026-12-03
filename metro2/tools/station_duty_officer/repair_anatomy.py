"""TZ73.3: repair real source boundaries and anatomical hand coordinates.

Offline source editing only. No Godot scene, render, import or export.
"""
import copy
import json
import argparse
from os.path import relpath
from collections import Counter, defaultdict
import numpy as np
import correct_visual_defects as core

ROOT = core.ROOT
ASSETS = core.ASSETS
OFFICER_SOURCE="4b9d163923117a2ec9ead6e1261f4c4a267b981c"
PASSENGER_SOURCE="fa466daffe3452989992ae901d6e1c501038eefc"


def grip(m, position, joints, weights, mode):
    # This rig's palm lies in YZ, with its normal along -X. Z, not X,
    # separates the four fingers. Preserve each finger's cross section.
    local = m.local(position, "RightHand")
    target = local.copy()
    strength = ((joints == m.bones["RightHand"]) * weights).sum(1)
    centres = np.array([.029, .000, -.025, -.044])
    bases = np.array([.094, .098, .090, .078])
    lengths = np.array([.058, .066, .062, .045])
    digit = np.abs(local[:, 2, None] - centres).argmin(1)
    for i in range(4):
        mask = (digit == i) & (local[:, 1] > bases[i]) & (strength > .05)
        # The thumb is separate from the positive-Z index finger.
        mask &= ~((local[:, 0] < -.029) & (local[:, 2] > .035))
        d = np.maximum(0, local[mask, 1] - bases[i])
        angle = (2.65 if mode == "disc" else 1.15) * np.clip(d / lengths[i], 0, 1)
        radius = lengths[i] / (2.65 if mode == "disc" else 1.15)
        source_axis_x = -.004 - .014 * np.clip(d / lengths[i], 0, 1)
        cross = local[mask, 0] - source_axis_x
        target[mask, 0] = -.004 - radius * (1 - np.cos(angle)) + cross * np.cos(angle)
        target[mask, 1] = bases[i] + radius * np.sin(angle) + cross * np.sin(angle)
    thumb = (local[:, 0] < -.025) & (local[:, 2] > .026) & (local[:, 1] > .035) & (strength > .05)
    t = np.clip((local[thumb, 1] - .035) / .045, 0, 1)
    t = t * t * (3 - 2 * t)
    target[thumb, 0] += (.014 if mode == "disc" else .012) * t
    target[thumb, 1] += .010 * t
    target[thumb, 2] -= .020 * t
    # A continuous weight avoids tearing at the old >0.6 hand-weight boundary.
    target = local + (target - local) * strength[:, None]
    result=position.copy()
    changed=np.any(np.abs(target-local)>1e-9,axis=1)
    result[changed]=m.global_points(target[changed], "RightHand")
    return result


def finish_primitive(m, points, faces, material, joints, weights, normal=None):
    p = m.surface(points, faces, material, "Hips", weights=(joints, weights))
    if normal is not None: p["attributes"]["NORMAL"] = m.add(normal, "VEC3")
    return p


def boundary_loops(position, triangles):
    # Weld UV seam duplicates for topology only; preserve every original vertex
    # and its real skin weights in the output surface.
    _, inverse = np.unique(np.round(position, 5), axis=0, return_inverse=True)
    faces = inverse[triangles]
    counts = Counter(tuple(sorted((int(t[i]), int(t[(i + 1) % 3])))) for t in faces for i in range(3))
    edges = {}
    representative = {}
    for original, face in zip(triangles, faces):
        for i in range(3):
            a, b = int(face[i]), int(face[(i + 1) % 3])
            if counts[tuple(sorted((a, b)))] == 1:
                edges[a] = b; representative[a] = int(original[i])
    loops = []; visited = set()
    for start in edges:
        if start in visited: continue
        loop = []; current = start
        while current not in visited and current in edges:
            visited.add(current); loop.append(representative[current]); current = edges[current]
        if current == start: loops.append(np.array(loop, dtype=int))
    return loops


def extend_leg(m, loop, position, joints, weights, material):
    source = position[loop]; centre = source.mean(0); side = "Right" if centre[0] < 0 else "Left"
    lower = centre[1] < .35
    angle = np.arctan2(source[:, 2] - centre[2], source[:, 0] - centre[0])
    points = [source]; js = [joints[loop]]; ws = [weights[loop]]
    if lower:
        sections = [(.190, .032, .036), (.145, .027, .033), (.100, .023, .030), (.060, .022, .031), (.037, .017, .026)]
    else:
        sections = [(.735, .071, .069), (.795, .070, .067), (.850, .061, .060)]
    for y, rx, rz in sections:
        x = centre[0] if lower else float(m.bind[m.bones[side + "UpLeg"]][0, 3])
        z = .014 if lower else .023
        points.append(np.c_[x + rx * np.cos(angle), np.full(len(loop), y), z + rz * np.sin(angle)])
        blend = np.clip((centre[1] - y) / (centre[1] - .10), 0, 1) if lower else np.clip((y - centre[1]) / .15, 0, 1)
        # Carry the exact seam weights into the first ring, then progressively
        # bind to the existing foot/thigh. Nothing moves independently.
        target = m.bones[side + ("Foot" if lower else "UpLeg")]
        ring_j = np.zeros((len(loop), 4), dtype=int); ring_w = np.zeros((len(loop), 4))
        for k in range(len(loop)):
            influences = defaultdict(float)
            for joint, weight in zip(joints[loop[k]], weights[loop[k]]): influences[int(joint)] += float(weight) * (1 - blend)
            influences[target] += blend
            top = sorted(influences.items(), key=lambda p: -p[1])[:4]
            for col, (joint, weight) in enumerate(top): ring_j[k, col] = joint; ring_w[k, col] = weight
            ring_w[k] /= ring_w[k].sum()
        js.append(ring_j); ws.append(ring_w)
    count = len(loop); faces = []
    for row in range(len(points) - 1):
        for i in range(count):
            a = row * count + i; b = row * count + (i + 1) % count; c = a + count; d = b + count
            faces.extend([(a, c, b), (b, c, d)])
    all_points = np.concatenate(points); all_j = np.concatenate(js); all_w = np.concatenate(ws)
    cap = all_points[-count:].mean(0); index = len(all_points)
    all_points = np.vstack([all_points, cap]); all_j = np.vstack([all_j, all_j[-1]]); all_w = np.vstack([all_w, all_w[-1]])
    for i in range(count): faces.append(((len(points)-1)*count+i, index, (len(points)-1)*count+(i+1)%count))
    return finish_primitive(m, all_points, faces, material, all_j, all_w)


def pumps(m, side, material):
    x = float(m.bind[m.bones[side + "Foot"]][0, 3]); count = 48
    theta = np.arange(count) * 2 * np.pi / count
    sin = np.sin(theta); cos = np.cos(theta)
    width = .041 * (1 - .16 * np.maximum(cos, 0))
    outer_x = x + width * sin; outer_z = .067 + .115 * cos
    bottom = .010 + .023 * np.clip(-cos, 0, 1)
    rings = [np.c_[outer_x, bottom, outer_z],
             np.c_[x + width * 1.015 * sin, bottom + .022, outer_z],
             np.c_[x + .027 * sin, .088 - .022 * cos, .014 + .040 * cos],
             np.c_[x + .0255 * sin, .0865 - .022 * cos, .014 + .0385 * cos]]
    pts = np.concatenate(rings); faces = []
    for row in range(3):
        for i in range(count):
            j = (i + 1) % count; a = row*count+i; b = row*count+j; c=a+count;d=b+count
            faces.extend([(a,b,c),(b,d,c)])
    # The only upper opening is the continuous ankle rim; the vamp is closed.
    for i in range(1,count-1): faces.append((0,i+1,i))
    shoe = m.surface(pts,faces,material,side+"Foot")
    # A narrow, curved heel footprint, rather than a rectangular plank sole.
    pts=[];faces=[]
    for y,rx,rz in [(0,.023,.023),(.034,.026,.026)]:
        for i in range(24):
            a=i*2*np.pi/24;pts.append([x+rx*np.sin(a),y,-.017+rz*np.cos(a)])
    for i in range(24):
        j=(i+1)%24;faces.extend([(i,j,24+i),(j,24+j,24+i)])
    for i in range(1,23):faces.extend([(0,i+1,i),(24,24+i,25+i)])
    heel=m.surface(pts,faces,material,side+"Foot")
    return [shoe,heel]


def split(poly, a, b):
    """Split a barycentric polygon by an XY half-plane, retaining exact skinning."""
    inside=[];outside=[]
    def value(v): return (b[0]-a[0])*(v[1]-a[1])-(b[1]-a[1])*(v[0]-a[0])
    for i,p in enumerate(poly):
        q=poly[(i+1)%len(poly)];vp=value(p);vq=value(q)
        (inside if vp>=0 else outside).append(p)
        if (vp>=0)!=(vq>=0):
            cross=p+(q-p)*(vp/(vp-vq));inside.append(cross);outside.append(cross)
    return inside,outside


def garment(m, original, white, navy):
    a=original["attributes"];pos=m.read(a["POSITION"]);normal=m.read(a["NORMAL"])
    joints=m.read(a["JOINTS_0"]).astype(int);weights=m.read(a["WEIGHTS_0"])
    tri=m.read(original["indices"]).astype(int).reshape(-1,3)
    chunks={white:[],navy:[]}
    opening=[(-.071,1.350),(0,1.178),(.071,1.350)]
    for ids in tri:
        points=pos[ids]
        # Each row carries position followed by barycentric source weights.
        poly=[np.r_[points[i],np.eye(3)[i]] for i in range(3)]
        if points[:,2].mean()<.045 or points[:,1].max()<1.178:
            chunks[navy].append((poly,ids));continue
        for i in range(3):
            if len(poly)<3:break
            poly,out=split(poly,opening[i],opening[(i+1)%3])
            if len(out)>=3:chunks[navy].append((out,ids))
        if len(poly)>=3:chunks[white].append((poly,ids))
    result=[]
    for mat,polygons in chunks.items():
        pp=[];nn=[];jj=[];ww=[];faces=[]
        for poly,ids in polygons:
            start=len(pp)
            for vertex in poly:
                pp.append(vertex[:3]);bary=vertex[3:];n=bary@normal[ids];nn.append(n/max(np.linalg.norm(n),1e-8))
                influences=defaultdict(float)
                for influence,factor in zip(ids,bary):
                    for j,w in zip(joints[influence],weights[influence]):influences[int(j)]+=float(w*factor)
                top=sorted(influences.items(),key=lambda p:-p[1])[:4];j=[0]*4;w=[0.0]*4
                for k,(bone,value) in enumerate(top):j[k]=bone;w[k]=value
                jj.append(j);ww.append(np.array(w)/max(sum(w),1e-8))
            for k in range(1,len(poly)-1):faces.append((start,start+k,start+k+1))
        result.append(finish_primitive(m,pp,faces,mat,jj,ww,nn))
    return result


def officer():
    core.SOURCE_REF=OFFICER_SOURCE
    previous=core.Model(ASSETS/"station_duty_officer/station_duty_officer.glb")
    core.SOURCE_REF=None
    m=core.Model(ASSETS/"woman-skirt.glb")
    # glTF image URIs are relative to the GLB, not the project. Rebase when
    # saving the derivative in its own folder; never duplicate the textures.
    for image in m.g.get("images",[]):
        uri=image.get("uri","")
        if uri and not uri.startswith("data:"):
            image["uri"]=relpath(m.path.parent/uri,previous.path.parent).replace("\\", "/")
    m.path=previous.path
    # Keep precisely the service NPC's existing animation set. Passenger-only
    # seated clips must not enlarge the service package as a side effect.
    clips=set(json.loads(previous.path.with_name("model.json").read_text())["animations"])
    m.g["animations"]=[a for a in m.g.get("animations",[]) if a["name"].split("/")[-1] in clips]
    # Keep the original material/image indices, rig and animation channels.
    material={}
    for name in ("Uniform navy wool","White shirt cotton","Red piping and pilotka","Brass buttons and insignia","Black leather pumps","Signal disc enamel","Signal disc dark centre"):
        material[name]=len(m.g["materials"]);m.g["materials"].append(copy.deepcopy(previous.g["materials"][previous.material(name)]))
    navy=material["Uniform navy wool"];white=material["White shirt cotton"];red=material["Red piping and pilotka"];gold=material["Brass buttons and insignia"];black=material["Black leather pumps"]
    m.g["materials"].append({"name":"Continuous duty leg skin","pbrMetallicRoughness":{"baseColorFactor":[.64,.405,.305,1],"roughnessFactor":.76,"metallicFactor":0}})
    skinmat=len(m.g["materials"])-1
    original=list(m.primitives);a=original[0]["attributes"]
    position=m.read(a["POSITION"]);normal=m.read(a["NORMAL"]);joints=m.read(a["JOINTS_0"]).astype(int);weights=m.read(a["WEIGHTS_0"])
    transformed=grip(m,position,joints,weights,"disc")
    pos_id=m.add(transformed,"VEC3")
    output=[]
    for i in (0,1,2,3,6):
        p=copy.deepcopy(original[i])
        if i==0:
            tri=m.read(p["indices"]).astype(int).reshape(-1,3);legs=position[tri].mean(1)[:,1]<.90
            for select,mat in ((~legs,0),(legs,skinmat)):
                q=copy.deepcopy(p);q["indices"]=m.add(tri[select].reshape(-1,1),"SCALAR",5125);q["material"]=mat;q["attributes"]["POSITION"]=pos_id
                if mat==0:q["attributes"]["NORMAL"]=m.add(core.normals(transformed,tri),"VEC3")
                output.append(q)
            for loop in boundary_loops(position,tri):
                if position[loop,1].max()<.90:output.append(extend_leg(m,loop,position,joints,weights,skinmat))
        else:output.append(p)
    for side in ("Right","Left"):output.extend(pumps(m,side,black))
    output.extend(garment(m,original[5],white,navy))

    # Exact barycentric projection onto the front garment, with source skinning.
    cloth=m.read(original[5]["indices"]).astype(int).reshape(-1,3)
    def front(x,y,lift=.0015):
        best=None
        for ids in cloth:
            p=position[ids];matrix=np.vstack([p[:,0],p[:,1],np.ones(3)])
            if abs(np.linalg.det(matrix))<1e-9:continue
            bary=np.linalg.solve(matrix,[x,y,1])
            if bary.min()<-1e-5:continue
            z=float(bary@p[:,2])
            if best is None or z>best[0]:best=(z,ids,bary)
        if best is None:raise ValueError('Uniform detail outside source garment: '+str((x,y)))
        z,ids,bary=best;influences=defaultdict(float)
        for idx,factor in zip(ids,bary):
            for j,w in zip(joints[idx],weights[idx]):influences[int(j)]+=float(w*factor)
        top=sorted(influences.items(),key=lambda p:-p[1])[:4];jj=[0]*4;ww=[0.0]*4
        for k,(j,w) in enumerate(top):jj[k]=j;ww[k]=w
        return [x,y,z+lift],jj,np.array(ww)/sum(ww)
    def detail(xys,mat,lift=.0015):
        data=[front(x,y,lift) for x,y in xys];pts=np.array([v[0] for v in data]);faces=[(0,i,i+1) for i in range(1,len(pts)-1)]
        if np.cross(pts[1]-pts[0],pts[2]-pts[0])[2]<0:faces=[(a,c,b) for a,b,c in faces]
        output.append(finish_primitive(m,pts,faces,mat,[v[1] for v in data],[v[2] for v in data]))
    # Collar and tie rest on the shirt. All edges move with the same garment.
    detail([(-.028,1.338),(-.003,1.330),(-.022,1.302),(-.052,1.333)],white,.0025)
    detail([(.028,1.338),(.003,1.330),(.022,1.302),(.052,1.333)],white,.0025)
    detail([(-.009,1.321),(.009,1.321),(.012,1.234),(0,1.215),(-.012,1.234)],navy,.0035)
    for s in (-1,1):
        detail([(s*.068,1.337),(s*.095,1.302),(s*.025,1.183),(s*.045,1.285)],navy,.002)
        detail([(s*.052,.981),(s*.095,.986),(s*.095,.983),(s*.052,.978)],red,.001)
    for y in (1.147,1.059,.971,.891):
        centre,j,w=front(.018,y,.003)
        # Domed button with eight rings, fitted to the actual jacket surface.
        pts=[];faces=[]
        for radius,depth in ((.0065,0),(.0065,.0015),(.0045,.003),(.0001,.0035)):
            for i in range(16):
                angle=i*2*np.pi/16;pts.append(np.array(centre)+[radius*np.cos(angle),radius*np.sin(angle),depth])
        for row in range(3):
            for i in range(16):
                a=row*16+i;b=row*16+(i+1)%16;c=a+16;d=b+16;faces.extend([(a,b,c),(b,d,c)])
        output.append(finish_primitive(m,pts,faces,gold,np.tile(j,(len(pts),1)),np.tile(w,(len(pts),1))))

    def shoulder_point(x,z):
        best=None
        for ids in cloth:
            p=position[ids];matrix=np.vstack([p[:,0],p[:,2],np.ones(3)])
            if abs(np.linalg.det(matrix))<1e-9:continue
            bary=np.linalg.solve(matrix,[x,z,1])
            if bary.min()<-1e-5:continue
            y=float(bary@p[:,1])
            if best is None or y>best[0]:best=(y,ids,bary)
        if best is None:raise ValueError('Epaulette outside source shoulder')
        y,ids,bary=best;influences=defaultdict(float)
        for idx,factor in zip(ids,bary):
            for j,w in zip(joints[idx],weights[idx]):influences[int(j)]+=float(w*factor)
        top=sorted(influences.items(),key=lambda p:-p[1])[:4];jj=[0]*4;ww=[0.0]*4
        for k,(j,w) in enumerate(top):jj[k]=j;ww[k]=w
        return [x,y+.0015,z],jj,np.array(ww)/sum(ww)
    for sign in (-1,1):
        data=[shoulder_point(sign*x,z) for x,z in ((.090,.035),(.163,.035),(.163,.058),(.090,.058))]
        pts=np.array([v[0] for v in data]);faces=[(0,1,2),(0,2,3)]
        if np.cross(pts[1]-pts[0],pts[2]-pts[0])[1]<0:faces=[(a,c,b) for a,b,c in faces]
        output.append(finish_primitive(m,pts,faces,navy,[v[1] for v in data],[v[2] for v in data]))
        # A stitched brass edge follows the same deforming shoulder surface.
        data=[shoulder_point(sign*x,z) for x,z in ((.094,.055),(.159,.055),(.159,.0565),(.094,.0565))]
        pts=np.array([v[0] for v in data]);pts[:,1]+=.0006
        faces=[(0,1,2),(0,2,3)]
        if np.cross(pts[1]-pts[0],pts[2]-pts[0])[1]<0:faces=[(a,c,b) for a,b,c in faces]
        output.append(finish_primitive(m,pts,faces,gold,[v[1] for v in data],[v[2] for v in data]))

    # A fore/aft folded pilotka, extended forward to the forehead. Its lower
    # band, side walls and central fold share one head-bound construction.
    n=64;pts=[]
    for row in range(4):
        for i in range(n):
            angle=i*2*np.pi/n;xx=np.cos(angle);zz=np.sin(angle)
            width=(.077,.078,.068,.010)[row];depth=(.105,.106,.102,.100)[row]
            base=1.555-.019*zz
            y=base if row==0 else (base+.013 if row==1 else (1.654+.012*abs(zz) if row==2 else 1.636+.016*abs(zz)))
            pts.append([width*xx,y,.030+depth*zz])
    faces=[]
    for row in range(3):
        for i in range(n):
            a=row*n+i;b=row*n+(i+1)%n;c=a+n;d=b+n;faces.extend([(a,c,b),(b,c,d)])
    for i in range(1,n-1):faces.append((3*n,3*n+i+1,3*n+i))
    output.append(m.surface(pts,faces,red,"Head"))
    trim=[]
    for dy in (0,.0013):
        for i in range(n):
            angle=i*2*np.pi/n;trim.append([.0784*np.cos(angle),1.568-.019*np.sin(angle)+dy,.030+.1064*np.sin(angle)])
    faces=[]
    for i in range(n):
        j=(i+1)%n;faces.extend([(i,n+i,j),(j,n+i,n+j)])
    output.append(m.surface(trim,faces,gold,"Head"))

    # Native palm X is the normal; fingers run along Y and span Z. A handle
    # crosses the four fingers along Z, at the centre of their closed arc.
    for i,p in enumerate(previous.primitives):
        title=previous.g["materials"][p["material"]].get("name","")
        if title not in ("Signal disc enamel","Signal disc dark centre"):continue
        points=previous.read(p["attributes"]["POSITION"]);local=previous.local(points,"RightHand")
        # TZ73.2 rotated the original Y-axis prop to X. Recover its longitudinal
        # coordinate, then place that axis across the new anatomical grip.
        longitudinal=local[:,0].copy();transverse=.068-local[:,1]
        local[:,0]=-.030+(local[:,2]+.016)
        local[:,1]=.105+transverse
        local[:,2]=longitudinal
        mat=material[title]
        output.append(m.surface(m.global_points(local,"RightHand"),previous.read(p["indices"]).astype(int).reshape(-1,3),mat,"RightHand"))
    m.g["meshes"][0]["primitives"]=output
    m.g["nodes"][0]["name"]="StationDutyOfficer"
    m.g.setdefault("extras",{})["tz73_3"]="Source boundary-joined legs, closed pump vamp, garment-integrated shirt and anatomical YZ palm grip."
    digest=m.save()
    path=m.path.with_name("model.json");profile=json.loads(path.read_text());profile["model_sha256"]=digest
    profile["uniform"]="Continuous skinned leg extensions, closed-vamp pumps, integrated shirt opening with garment weights, forehead-fitted folded pilotka."
    profile["tz73_3"]={"hand_axes":"palm YZ; normal -X; four finger centres along Z", "leg_seams":"Exact source boundary positions and weights retained at all four leg openings", "shirt":"Clipped directly into original garment triangles, no intersecting white underlay", "validation":"Owner review pending; ZERO TESTING"}
    path.write_text(json.dumps(profile,ensure_ascii=False,indent=2)+"\n")
    return digest


def phone_model(path):
    # Use the saved original model: do not accumulate earlier hand distortions.
    core.SOURCE_REF=PASSENGER_SOURCE
    m=core.Model(path);core.SOURCE_REF=None
    # Keep the published shoulder corrections while replacing only PhoneGrip.
    # The untouched source topology allows a smooth per-digit bend.
    a=m.primitives[0]["attributes"];pos=m.read(a["POSITION"]);j=m.read(a["JOINTS_0"]).astype(int);w=m.read(a["WEIGHTS_0"])
    target=grip(m,pos,j,w,"phone");faces=np.concatenate([m.read(p["indices"]).astype(int).reshape(-1,3) for p in m.primitives])
    normal=m.read(a["NORMAL"]);base=core.normals(pos,faces);new=core.normals(target,faces)
    delta=np.zeros_like(normal);changed=np.any(np.abs(new-base)>1e-7,axis=1)
    adjusted=normal[changed]+new[changed]-base[changed]
    adjusted/=np.maximum(np.linalg.norm(adjusted,axis=1)[:,None],1e-8)
    delta[changed]=adjusted-normal[changed]
    morph=m.morph(target-pos);morph_normal=m.morph(delta)
    for p in m.primitives:p["targets"]=[{"POSITION":morph,"NORMAL":morph_normal}]
    m.g["meshes"][0].update(weights=[0.0],extras={"targetNames":["PhoneGrip"]})
    m.g.setdefault("extras",{})["tz73_3"]="Anatomical YZ-palm grip; original finger cross sections and wrist preserved."
    return m.save()


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source-ref",default=OFFICER_SOURCE)
    parser.add_argument("--passenger-source-ref",default=PASSENGER_SOURCE)
    args=parser.parse_args();OFFICER_SOURCE=args.source_ref;PASSENGER_SOURCE=args.passenger_source_ref
    print("officer",officer())
    for name in ("woman-suit.glb","woman-suit-low.glb"):print(name,phone_model(ASSETS/name))
    path=ASSETS/"manifest.json";manifest=json.loads(path.read_text())
    for item in manifest["models"]:
        if item["file"] in ("woman-suit.glb","woman-suit-low.glb"):item["bytes"]=(ASSETS/item["file"]).stat().st_size
    path.write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+"\n")
