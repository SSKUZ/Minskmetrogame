extends "res://modules/line/line_path.gd"
## The same LinePath, with a PROJECT depot turnout; no motion controller.
var depot_merge_high := -INF
var depot_merge_low := -INF
var depot_track_shift := 0.0

func position_at(z: float, track_x: float = 0.992) -> Vector3:
    var result: Vector3 = super.position_at(z, track_x)
    if is_equal_approx(track_x, -11.732) and is_finite(depot_merge_high) and depot_merge_high > depot_merge_low and z < depot_merge_high:
        var u: float = clampf((depot_merge_high-z)/(depot_merge_high-depot_merge_low),0,1)
        result.x += depot_track_shift * smoothstep(0,1,u)
    return result
