extends "res://modules/stations/institut_kultury/track_detail.gd"
## Optional TZ75.5 attachment: the SAME station profiles, materials and pitches.
## Original tunnel shells stay intact; only their private track instances differ.
var _span := 32.0
var _track_origin_z := -20.888
var _transition := Vector4(8.5,12.0,13.0,16.0)

func configure_profile_transition(zones: Array,track_origin: float) -> void:
    _transition=Vector4(float(zones[0]),float(zones[1]),float(zones[2]),float(zones[3]))
    _track_origin_z=track_origin
var _socket_z := 0.0
var _outward := 1.0
var _mouth_width := 2.04

func _ready() -> void:
    pass # No station parent/hide pass: the connector calls build_span explicitly.

func build_span(length_m: float,socket_z: float,outward: float,mouth_width: float) -> void:
    _span=length_m;_socket_z=socket_z;_outward=outward;_mouth_width=mouth_width
    metal=_mat(Color("#9ca9af"),0.83,0.27)
    rust=_mat(Color("#4d443b"),0.63,0.57)
    fixing=_mat(Color("#292d2e"),0.65,0.52)
    tie=_grain(Color("#292d2b"),true)
    ballast=_grain(Color("#383b38"),false)
    for i in range(ceili(_span)):
        var a := float(i);var b := minf(_span,a+1)
        var centre := Vector3(0,0,(a+b)*.5)
        _box(Vector3(3.18,.22,b-a),centre+Vector3(0,-.44,0),ballast)
        for side in [-1.0,1.0]:
            var rail := centre+Vector3(side*GAUGE_HALF,0,0)
            _box(Vector3(.145,.032,b-a),rail+Vector3(0,-.166,0),rust)
            _box(Vector3(.021,.100,b-a),rail+Vector3(0,-.100,0),rust)
            _box(Vector3(.081,.022,b-a),rail+Vector3(0,-.040,0),rust)
            _box(Vector3(.068,.029,b-a),rail+Vector3(0,-.0145,0),metal)
    # Maintain the station's GLOBAL sleeper phase, even when a sleeper crosses
    # the portal datum. Clip each external piece instead of doubling a sleeper.
    var first := _track_origin_z+.325
    var lo := minf(_socket_z,_socket_z+_outward*_span)
    var hi := maxf(_socket_z,_socket_z+_outward*_span)
    for i in range(floori((lo-first)/.65)-1,ceili((hi-first)/.65)+2):
        var z := (first+float(i)*.65-_socket_z)/_outward
        _part(Vector3(2.72,.20,.285),Vector3(0,-.28,z),tie)
        for side in [-1.0,1.0]:
            var x: float=side*GAUGE_HALF
            _part(Vector3(.30,.023,.235),Vector3(x,-.176,z),fixing)
            for offset in [-.108,.108]:
                var p := Vector3(x+float(offset),-.143,z)
                _part(Vector3(.043,.047,.16),p,fixing)
                for dz in [-.071,.071]:
                    var at := p+Vector3(0,.032,float(dz))
                    if at.z>=.018 and at.z<=_span-.018: _cylinder(.018,.019,at,metal)
        for side in [-1.0,1.0]: _part(Vector3(.08,.012,.25),Vector3(side*1.28,-.174,z),fixing)
    var porcelain := _mat(Color("#c0c1b1"),.05,.48)
    var cover := _grain(Color("#5d5343"),true)
    _box(Vector3(.085,.12,_span),Vector3(1.48,.225,_span*.5),rust)
    _box(Vector3(.13,.035,_span),Vector3(1.48,.15,_span*.5),metal)
    for i in range(floori((lo-_track_origin_z)/4)-1,ceili((hi-_track_origin_z)/4)+1):
        var a := (_track_origin_z+float(i)*4-_socket_z)/_outward
        var b := (_track_origin_z+float(i+1)*4-_socket_z)/_outward
        var near := minf(a,b)+.0075;var far := maxf(a,b)-.0075
        _part(Vector3(.27,.055,far-near),Vector3(1.48,.325,(near+far)*.5),cover)
        _part(Vector3(.025,.16,far-near),Vector3(1.625,.245,(near+far)*.5),cover)
    for i in range(floori((lo-_track_origin_z-1)/2)-1,ceili((hi-_track_origin_z-1)/2)+1):
        var z := (_track_origin_z+1+float(i)*2-_socket_z)/_outward
        _part(Vector3(.26,.055,.19),Vector3(1.48,-.06,z),fixing)
        if z<.084 or z>_span-.084: continue
        _cylinder(.070,.16,Vector3(1.48,.025,z),porcelain)
        for y in [-.010,.040,.082]: _cylinder(.084,.018,Vector3(1.48,float(y),z),porcelain)
        _part(Vector3(.19,.036,.13),Vector3(1.48,.118,z),metal)
    # Complete the shoulders beneath the lining without raising/recolouring
    # the station's central ballast bed. Native tunnel floor datum is retained.
    for i in range(ceili(_span*2)):
        var a := float(i)*.5;var b := minf(_span,a+.5)
        var z := (a+b)*.5
        var wa := lerpf(_mouth_width,3.166171875,smoothstep(_transition.x,_transition.y,a))
        var wb := lerpf(_mouth_width,3.166171875,smoothstep(_transition.x,_transition.y,b))
        wa=lerpf(wa,3.15,smoothstep(_transition.z,_transition.w,a))
        wb=lerpf(wb,3.15,smoothstep(_transition.z,_transition.w,b))
        var width := maxf(wa,wb)+.01
        var top := lerpf(-.33,-.29,smoothstep(_transition.x,_transition.y,b))
        for side in [-1.0,1.0]:
            _box(Vector3(width-1.59,.18,b-a),Vector3(side*(width+1.59)*.5,top-.09,z),ballast)
    _flush()

func _part(size: Vector3,p: Vector3,mat: Material) -> void:
    var low := maxf(0,p.z-size.z*.5)
    var high := minf(_span,p.z+size.z*.5)
    if high<=low: return
    _box(Vector3(size.x,size.y,high-low),Vector3(p.x,p.y,(low+high)*.5),mat)

func _batch(kind: String,mat: Material,pose: Transform3D) -> void:
    # Bound light selection to an 8 m object, not the whole 32 m preview span.
    var key := kind+str(mat.get_instance_id())+"_"+str(floori(pose.origin.z/8))
    if not batches.has(key): batches[key]={"kind":kind,"mat":mat,"poses":[]}
    batches[key].poses.append(pose)
