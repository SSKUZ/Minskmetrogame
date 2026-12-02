extends RefCounted
var session: Node
func configure(owner_session: Node) -> void:
    session = owner_session
func event(kind: String, data: Dictionary = {}) -> void:
    session.event.emit(kind, data.duplicate(true))
