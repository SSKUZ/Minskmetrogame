extends Node3D
## One reusable, reversible station attachment. Geometry stays in native metres.
## The deployed TZ69 builder supplies the actual profile/resources and 16 m section.
const Geometry = preload("res://modules/tunnel_connector/portal_geometry.gd")
const LENGTH := 16.0
var _originals: Array[GeometryInstance3D] = []
var _replacements: Array[Node3D] = []
var _station: Node3D
var error_message := ""
var _geometry := Geometry.new()

func prepare(station: Node3D, binding: Dictionary, tunnel_scene: PackedScene) -> bool:
    _station = station
    if binding.get("standard","") != "MetroTunnelConnector/1" or binding.get("sockets",[]).size()!=4:
        error_message = "Неподдерживаемый интерфейс станции"
        return false
    # Long stair/exit halls may require the throat to remain narrow longer.
    # The existing tunnel section is ALWAYS 16 m; only this reusable loft varies.
    var connector_length: float=float(binding.get("connector_length_m",LENGTH))
    var transition: Array=binding.get("profile_transition_m",[8.5,12.0,13.0,LENGTH])
    if not is_finite(connector_length) or connector_length<16.0 or connector_length>48.0 or transition.size()!=4:
        error_message="Некорректная длина сопряжения"
        return false
    if not (0.0<float(transition[0]) and float(transition[0])<float(transition[1]) and float(transition[1])<=float(transition[2]) and float(transition[2])<float(transition[3]) and is_equal_approx(float(transition[3]),connector_length)):
        error_message="Некорректные зоны перехода профиля"
        return false
    if connector_length>LENGTH and not binding.has("trackwork_builder"):
        error_message="Удлинённому сопряжению нужен станционный профиль пути"
        return false
    # TZ75.4 also clears the 25 m Pobedy upper fare concourse before expansion.
    # Publish revision 3 with all three reconciled TZ75.4 station bindings.
    set_meta("connector_interface_revision",3)
    set_meta("connector_length_m",connector_length)
    var provider: Node3D = tunnel_scene.instantiate() as Node3D
    # Deliberately outside the tree: no pool, process loop or default section.
    if provider==null or not provider.has_method("_prepare_bank") or not provider.has_method("make_section"):
        if provider!=null: provider.free()
        error_message = "Нужен существующий тоннель ТЗ №69 (0c0d817)"
        return false
    provider.call("_prepare_bank")
    # Match the actual tessellated source, including Catmull-Rom overshoot;
    # PROFILE's nominal 3.15 m is not the final mesh bounding half-width.
    var profile: Array[Vector2] = []
    var width := 0.0
    var top := -INF
    for i in range(41):
        var p: Vector2 = provider.call("_smooth_profile",float(i)/4.0)
        profile.append(p)
        width = maxf(width,absf(p.x))
        top = maxf(top,p.y)
    set_meta("technical_rectangle",{"half_width_m":width,"top_y_m":top,"bottom_y_m":profile[0].y})
    set_meta("source_commit",binding.tunnel_source_commit)
    var connections := Node3D.new()
    connections.name = "Connections"
    add_child(connections)
    for socket in binding.sockets:
        if not is_instance_valid(station) or not is_inside_tree():
            provider.free()
            return false
        var position := Vector3(float(socket.position[0]),float(socket.position[1]),float(socket.position[2]))
        var direction := float(socket.outward_z)
        # All module/socket frames remain right-handed. A required side change
        # is baked into PRIVATE meshes, with normals and winding also mirrored.
        var pose := Transform3D(Basis(Vector3.UP,PI if direction<0 else 0.0),position)
        var branch := Node3D.new()
        branch.name = str(socket.id)
        branch.transform = pose
        add_child(branch)
        _geometry.build_connector(branch,provider,binding,profile,width,top)
        var section: Node3D = provider.call("make_section",LENGTH,"D")
        if section==null:
            provider.free()
            error_message = "Тоннель ТЗ №69 не создал секцию 16 м"
            return false
        section.name = "ExistingTZ69Section16m"
        section.position.z = connector_length
        branch.add_child(section)
        for lamp in section.find_children("WallLight","OmniLight3D",true,false): lamp.visible = true
        if binding.has("trackwork_builder"):
            var builder := load(str(binding.trackwork_builder)) as Script
            if builder==null or not builder.can_instantiate():
                provider.free()
                error_message="Недоступен станционный профиль пути"
                return false
            _remove_native_trackwork(section,provider)
            var tracks: Node3D=builder.new()
            tracks.name="StationMatchedTrackwork"
            branch.add_child(tracks)
            if tracks.has_method("configure_profile_transition"):
                tracks.call("configure_profile_transition",transition,float(binding.track.existing_min_z))
            tracks.call("build_span",connector_length+LENGTH,float(socket.position[2]),direction,float(binding.station_mouth.half_width))
        if binding.has("spill_lighting"):
            var spill: Dictionary=binding.spill_lighting
            for i in range(spill.stations_m.size()):
                var light := OmniLight3D.new()
                light.name="PlatformSpill%02d" % i
                light.position=Vector3(0,float(spill.height_m),float(spill.stations_m[i]))
                light.light_color=Color(float(spill.color[0]),float(spill.color[1]),float(spill.color[2]))
                light.light_energy=float(spill.energies[i])
                light.omni_range=float(spill.ranges_m[i])
                light.omni_attenuation=1.35
                light.shadow_enabled=false
                branch.add_child(light)
        if direction!=float(socket.conductor_world_side): _geometry.mirror_children(branch)
        for label in ["Station","Tunnel"]:
            var marker := Marker3D.new()
            marker.name = str(socket.id)+label
            marker.transform = pose*Transform3D(Basis.IDENTITY,Vector3(0,0,0 if label=="Station" else connector_length))
            marker.set_meta("conductor_offset_m",1.48*float(socket.conductor_world_side)/direction)
            marker.set_meta("rail_head_y_m",0.0)
            connections.add_child(marker)
        await get_tree().process_frame
    provider.free()
    # Build private replacements while originals remain visible. Commit all
    # visibility changes together; a failed preparation never leaves half a cut.
    if not await _prepare_portals(binding): return false
    for node in _originals:
        if is_instance_valid(node): node.hide()
    for node in _replacements:
        if is_instance_valid(node): node.show()
    show()
    return true

func _prepare_portals(binding: Dictionary) -> bool:
    var volumes: Array[AABB] = []
    var mouth: Dictionary = binding.station_mouth
    for socket in binding.sockets:
        var x := float(socket.position[0])
        var z := float(socket.position[2])
        var outward := float(socket.outward_z)
        var retained := float(mouth.retain_depth)
        var extent := float(socket.get("existing_throat_depth",mouth.existing_throat_depth))
        var roof := float(mouth.existing_roof_top)
        var outer := float(mouth.existing_outer_half_width)
        # Only the existing external throat is replaced. Facade, crown and
        # the station-side decorative aperture retain their authored geometry.
        var low := z+retained if outward>0 else z-extent-.01
        volumes.append(AABB(Vector3(x-outer-.001,-.6,low),Vector3(outer*2+.002,roof+.601,extent-retained+.01)))
        # Running rail, foundation and conductor are trimmed exactly at datum,
        # independently of the retained facade depth. No doubled rails.
        var track_end := float(binding.track.existing_max_z if outward>0 else binding.track.existing_min_z)
        var track_low := z if outward>0 else track_end
        volumes.append(AABB(Vector3(x-1.72,-.65,track_low),Vector3(3.44,1.04,absf(track_end-z))))
    var nodes := _station.find_children("*","GeometryInstance3D",true,false)
    var processed := 0
    for item in nodes:
        var node := item as GeometryInstance3D
        if self.is_ancestor_of(node) or not node.is_visible_in_tree() or _protected(node): continue
        var pose: Transform3D = _station.global_transform.affine_inverse()*node.global_transform
        var local_bounds: AABB
        if node is MeshInstance3D: local_bounds = (node as MeshInstance3D).get_aabb()
        elif node is MultiMeshInstance3D: local_bounds = (node as MultiMeshInstance3D).get_aabb()
        else: continue
        var bounds: AABB = pose*local_bounds
        if not volumes.any(func(volume: AABB): return volume.intersects(bounds)): continue
        if node is MeshInstance3D:
            var original := node as MeshInstance3D
            if original.mesh==null: continue
            var replacement: ArrayMesh = await _geometry.subtract(original.mesh,pose,volumes,self)
            if replacement==null: continue
            var part := MeshInstance3D.new()
            part.mesh = replacement
            _copy_instance(original,part)
            for i in range(replacement.get_surface_count()): part.set_surface_override_material(i,original.get_surface_override_material(int(replacement.surface_get_name(i))))
            _stage(original,part)
        elif node is MultiMeshInstance3D:
            var original := node as MultiMeshInstance3D
            var mm := original.multimesh
            if mm==null or mm.mesh==null: continue
            var retained: Array[int] = []
            var parts: Array[Node3D] = []
            for i in range(mm.instance_count):
                var instance_pose: Transform3D = pose*mm.get_instance_transform(i)
                var replacement: ArrayMesh = null
                if volumes.any(func(volume: AABB): return volume.intersects(instance_pose*mm.mesh.get_aabb())):
                    replacement = await _geometry.subtract(mm.mesh,instance_pose,volumes,self)
                if replacement==null:
                    retained.append(i)
                elif replacement.get_surface_count()>0:
                    var part := MultiMeshInstance3D.new()
                    var one: Array[int] = [i]
                    part.multimesh = _geometry.copy_instances(mm,one,replacement)
                    _copy_instance(original,part)
                    parts.append(part)
                if i%128==127:
                    await get_tree().process_frame
                    if not is_instance_valid(_station): return false
            if retained.size()==mm.instance_count: continue
            var remaining := MultiMeshInstance3D.new()
            remaining.multimesh = _geometry.copy_instances(mm,retained,mm.mesh)
            _copy_instance(original,remaining)
            parts.append(remaining)
            for part in parts: _stage(original,part)
        processed += 1
        if processed%8==0:
            await get_tree().process_frame
            if not is_instance_valid(_station): return false
    return true

func _protected(node: Node) -> bool:
    var current: Node = node
    while current!=null and current!=_station:
        var label := str(current.name).to_lower()
        if "clock" in label or "mirror" in label or "advertising" in label: return true
        current = current.get_parent()
    return false

func _copy_instance(source: GeometryInstance3D, target: GeometryInstance3D) -> void:
    target.transform = source.transform
    target.layers = source.layers
    target.cast_shadow = source.cast_shadow
    target.material_override = source.material_override
    target.material_overlay = source.material_overlay
    target.extra_cull_margin = source.extra_cull_margin

func _stage(original: GeometryInstance3D, replacement: Node3D) -> void:
    replacement.name = str(original.name)+"_TZ75Private"
    replacement.hide()
    original.get_parent().add_child(replacement)
    _replacements.append(replacement)
    if original not in _originals: _originals.append(original)

func restore() -> void:
    for node in _originals:
        if is_instance_valid(node): node.show()
    _originals.clear()
    for node in _replacements:
        if is_instance_valid(node):
            node.hide()
            node.queue_free()
    _replacements.clear()
    hide()

func _exit_tree() -> void:
    restore()

func _remove_native_trackwork(section: Node3D,provider: Node3D) -> void:
    # Only generated PRIVATE section instances are changed, never the source
    # tunnel or its shared PackedScene/Mesh resources.
    for node in section.find_children("*","GeometryInstance3D",true,false):
        var label := str(node.name)
        # Godot may rename the second identically named Rail to @Mesh...;
        # identify both running rails by their source mesh as well as by name.
        var running_rail: bool = node is MeshInstance3D and ((node as MeshInstance3D).mesh==provider.get("_rail_profile") or (node as MeshInstance3D).mesh==provider.get("_rail"))
        if running_rail or label.begins_with("Rail") or label.begins_with("TrackFoundation") or label.begins_with("Sleepers") or label.begins_with("ContactRail"):
            node.hide()
            node.queue_free()
