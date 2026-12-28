extends "res://modules/line/line_path.gd"
## The existing LinePath with the authored underground depot's flat rail datum.
## No Uruchye outdoor ramp is applied to Malinovka's underground geometry.
var upper_z := -48.0
var depot_rail_y := 0.087:
    set(value):
        if depot_rail_y==value: return
        depot_rail_y=value
        pose_revision+=1
var depot_socket_z := -32.0:
    set(value):
        if depot_socket_z==value: return
        depot_socket_z=value
        pose_revision+=1

func configure_route(data: Dictionary, information: Dictionary) -> bool:
    if not super.configure_route(data,information): return false
    upper_z = float(data.depot_tunnel_upper_z)
    depot_rail_y = float(data.depot_rail_head_y)
    depot_socket_z = float(data.depot_socket_z)
    spans[0].high = upper_z
    lower_z = float(stations[-1].low)-float(data.get("boundary_tail_m",160.0))
    spans[-1].low=lower_z # Existing TZ69 span beyond the temporary boundary.
    refresh_pose_profile()
    return true

func position_at(z: float, track_x: float = 0.992) -> Vector3:
    var rail_y: float = depot_rail_y*(1.0-smoothstep(0,2,depot_socket_z-z))
    return Vector3(track_x+lateral(z),rail_y,z)
