extends "res://modules/line/line_passengers.gd"
## Bind the existing crowd/boarding service to the already configured V106.
## The host and NPCs share the same door queues, places and reservations.
func initialize_line(owner_line: Node3D, game: Node3D) -> void:
    _line=owner_line
    _game=game
    layout=game.layout
    boarding.layout=layout
    boarding.platform_root=self
    boarding.navigation=navigation

func add_platform(station: Dictionary, instance: Node3D) -> void:
    var index: int=int(station.index)
    var restored: bool=_platform_states.has(index)
    var existing: bool=_platforms.has(index)
    await super.add_platform(station,instance)
    if existing or not platform_ready(index): return
    var nav: RefCounted=_platforms[index].navigation
    var centre: float=nav.platform_area.get_center().x
    for person in agents:
        if person.space!="platform" or int(person.get_meta("origin_station",-1))!=index: continue
        if restored:
            person.set_meta("mini_platform_edge",signf(person.position.x-centre))
            continue
        # Keep companions on one edge and distribute the existing cohort between
        # both sides at intermediate stations. No new agents/models are created.
        var side: float=-1.0 if index>0 and (int(person.id)/2)%2==1 else 1.0
        var distance: float=maxf(1.0,absf(person.position.x-centre))
        person.position=nav.free_point(Vector3(centre+side*distance,nav.height,person.position.z))
        person.set_meta("mini_platform_edge",side)
