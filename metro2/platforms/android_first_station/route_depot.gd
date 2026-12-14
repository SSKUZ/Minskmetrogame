extends "res://modules/depots/depot_malinovka/depot_malinovka.gd"
## Preserve the authored depot's parked consists on neighbouring tracks.
## The playable V106 remains the separately instantiated route train.
func _parked_train(data: Dictionary) -> void:
    super._parked_train(data)

func _solid(size: Vector3,p: Vector3,material: String) -> void:
    if material!="column":
        super._solid(size,p,material)
        return
    # The authored chamfered shell owns the visible finish. Retain the original
    # solid collision core without drawing a second intersecting column skin.
    var body := StaticBody3D.new()
    body.position = p
    var shape := BoxShape3D.new()
    shape.size = size
    var hit := CollisionShape3D.new()
    hit.shape = shape
    body.add_child(hit)
    add_child(body)

func _box(size: Vector3,p: Vector3,material: String) -> void:
    # Recessed joint geometry must stay clear of the main wall's x=22 face.
    if material=="pit" and size.x<0.02 and p.x>21.98 and p.x<22.0:
        p.x = 21.98
    super._box(size,p,material)
