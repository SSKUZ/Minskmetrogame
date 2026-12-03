extends "res://scripts/station/uruchye_architecture.gd"
const CONNECTOR = preload("res://modules/station_tunnel_connector/connector.gd")

func _station_ends() -> void:
    if not await _line_checkpoint(): return
    # Solid end facades mask the round tunnel lining and the space above it.
    # Keep both train envelopes empty: the arch continues behind a short box throat.
    var facing := _stone(Color("#d0d2cc"),true)
    var cobalt := _mat(Color("#244c99"),0.22,0.4)
    var track_centers := PackedFloat32Array([-11.732,0.992])
    var half_width := 1.675
    var portal_top := 4.55
    var left := CX-9.70
    var right := CX+9.70
    for direction in [-1.0,1.0]:
        if not await _line_checkpoint(): return
        var end_z: float = -19.888 if direction < 0.0 else Z1
        var face_z: float = end_z+direction*0.25
        # A central opening above the platform datum connects the stair landing to the upper concourse.
        for span in [Vector2(left,CX-4.53),Vector2(CX+4.53,right)]:
            if not await _line_checkpoint(): return
            _box(Vector3(span.y-span.x,7.75-portal_top,0.50),Vector3((span.x+span.y)*0.5,(7.75+portal_top)*0.5,face_z),white)
        _box(Vector3(9.06,0.30,0.50),Vector3(CX,7.60,face_z),white)
        var segments := [
            Vector2(left,track_centers[0]-half_width),
            Vector2(track_centers[0]+half_width,track_centers[1]-half_width),
            Vector2(track_centers[1]+half_width,right)
        ]
        for segment in segments:
            if not await _line_checkpoint(): return
            var a: float = segment.x
            var b: float = segment.y
            var x := (a+b)*0.5
            _box(Vector3(b-a,portal_top+0.40,0.50),Vector3(x,(portal_top-0.40)*0.5,face_z),white)
            var inside_z: float = end_z-direction*0.012
            _box(Vector3(b-a,1.0,0.025),Vector3(x,0.5,inside_z),dark)
            _box(Vector3(b-a,0.30,0.028),Vector3(x,1.15,inside_z),cobalt)
            _box(Vector3(b-a,0.37,0.030),Vector3(x,1.49,inside_z),blue)
            _box(Vector3(b-a,2.85,0.032),Vector3(x,3.105,inside_z),facing)
        for track_x in track_centers:
            if not await _line_checkpoint(): return
            CONNECTOR.attach(get_parent(),"uruchye",1 if track_x>-5.37 else 2,track_x,end_z,direction,CONNECTOR.rectangle(half_width,portal_top),-26.388 if direction<0.0 else 98.612)
