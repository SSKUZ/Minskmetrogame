"""Instrument the staged diagnostic variant after all pinned overlays and converters."""
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import zipfile

ROOT = Path(sys.argv[1])
SOURCE = Path(__file__).parent
A = 'platforms/android_first_station/'
P = 'scripts/passengers/'
L = 'modules/line/'
G = 'modules/gameplay/'
BEFORE = {}

def sha(data):
    return hashlib.sha256(data).hexdigest()

def content(path):
    p = ROOT / path
    data = p.read_bytes()
    BEFORE.setdefault(path, sha(data))
    return data.decode()

def save(path, text):
    (ROOT / path).write_text(text, encoding='utf-8')

def change(path, old, new):
    text = content(path)
    if old not in text:
        raise RuntimeError(f'DIAGNOSTIC_HOOK_MISSING {path}: {old[:120]}')
    save(path, text.replace(old, new, 1))

def at_start(path, name, statement):
    text = content(path)
    pattern = rf'(^func {name}\([^\n]*\n)'
    changed, total = re.subn(pattern, lambda m: m[0] + '    ' + statement + '\n', text, flags=re.M)
    if total != 1:
        raise RuntimeError(f'DIAGNOSTIC_ENTRY_MISSING {path}:{name}')
    save(path, changed)

def wrap(path, name, key, *, asynchronous=False, units='0', extra='', before=''):
    text = content(path)
    declaration = re.compile(rf'^func {name}\(([^\n]*)\)(?:\s*->\s*(\S+?))?:\s*$', re.M)
    result = declaration.search(text)
    if result is None:
        raise RuntimeError(f'DIAGNOSTIC_SPAN_MISSING {path}:{name}')
    signature = result.group(0).strip()
    args, return_type = result.group(1), result.group(2)
    parameters = [item.split(':')[0].split('=')[0].strip() for item in args.split(',') if item.strip()]
    start = result.start()
    end = result.end()
    real_name = '_metro_original_' + name
    # Super calls target the owner's normal method name in base classes.
    # Give each class's helper a unique name so it cannot override one in its parent.
    real_name += '_' + Path(path).stem
    asynchronous = asynchronous or bool(re.search(r'\bawait\b', re.split(r'\n(?:static )?func ',text[end:],maxsplit=1)[0]))
    invocation = ('await ' if asynchronous else '') + real_name + '(' + ','.join(parameters) + ')'
    declarations = '    ' + before + '\n' if before else ''
    declarations += '    var metro_start: int = ' + ('Time.get_ticks_usec()' if asynchronous else 'MetroTrace.begin()') + '\n'
    if return_type!='void':
        declarations += f'    var metro_result: {return_type or "Variant"} = {invocation}\n'
    else:
        declarations += '    ' + invocation + '\n'
    if asynchronous:
        declarations += f'    var metro_elapsed: int = Time.get_ticks_usec()-metro_start\n    MetroTrace.cost("{key}.async_wall",metro_elapsed)\n'
    else:
        declarations += f'    var metro_elapsed: int = MetroTrace.end("{key}",metro_start,{units})\n'
    if extra:
        declarations += ''.join('    '+line+'\n' for line in extra.splitlines())
    if return_type!='void':
        declarations += '    return metro_result\n'
    save(path,text[:start]+signature+'\n'+declarations+'\n'+signature.replace('func '+name+'(', 'func '+real_name+'(',1)+text[end:])

def placement():
    p = A+'route_passengers.gd'
    change(p,'    var floor: Dictionary=get_world_3d().direct_space_state.intersect_ray(_floor_ray)',"""    var metro_ray_start: int = MetroTrace.begin()
    var floor: Dictionary=get_world_3d().direct_space_state.intersect_ray(_floor_ray)
    MetroTrace.end("physics.platform_ray",metro_ray_start,1)""")
    change(p,'    var hits: Array=space.intersect_shape(query,1)',"""    var metro_query_start: int = MetroTrace.begin()
    var hits: Array=space.intersect_shape(query,1)
    MetroTrace.end("physics.npc_capsule",metro_query_start,1)""")
    change(p,'    var expanded: Array=space.intersect_shape(query,32)',"""    metro_query_start = MetroTrace.begin()
    var expanded: Array=space.intersect_shape(query,32)
    MetroTrace.end("physics.npc_capsule_expanded",metro_query_start,1)""")

def train():
    path = A+'route_world.gd'
    change(path,'        if not node.failure.is_empty(): return {"ready":false,"error":{"code":"V106_ASSEMBLY_FAILED","message":node.failure}}', """        var installation: Dictionary = node.get_meta("train_prepared_installation",{})
        var mode: String = node.get_meta("train_variant","original")
        var construction_us := Time.get_ticks_usec()-int(node.get_meta("v106_constructor_start_us",Time.get_ticks_usec()))
        MetroTrace.cost("v106.construction_wall",construction_us)
        MetroTrace.event("v106_install",{"wall_us":construction_us,
            "result":installation,"mode":mode,"before":installation.get("before",{}),
            "after":MetroTrace.census_once(node.train) if is_instance_valid(node.train) else {}},true)
        if not node.failure.is_empty(): return {"ready":false,"error":{"code":"V106_ASSEMBLY_FAILED","message":node.failure}}
        MetroTrace.watch_module("v106",node.train)""")
    at_start(A+'route_train.gd','_ready','set_meta("v106_constructor_start_us",Time.get_ticks_usec())')
    path = 'scripts/v106_four_cars_preview.gd'
    change(path,'    if position==target: return\n    train.position=target',"""    MetroTrace.count("transform.train.root.requests")
    if position==target:
        MetroTrace.count("transform.train.root.skipped")
        return
    MetroTrace.count("transform.train.root.writes")
    MetroTrace.count("transform.train.root."+("stopped" if speed<.05 else "moving"))
    var metro_write_start: int = MetroTrace.begin()
    train.position=target
    MetroTrace.end("transform.train.root_scope",metro_write_start,1)""")
    path = L+'line_train.gd'
    change(path,'    if not rail_changed and _posed_root==root_pose and _posed_route==route_pose: return',"""    if not rail_changed and _posed_root==root_pose and _posed_route==route_pose:
        MetroTrace.count("transform.train.pose_reused")
        return
    MetroTrace.count("transform.train.pose_solved")""")
    change(path,'    if rail_changed: _pose_frames.clear()',"""    if rail_changed: _pose_frames.clear()
    var metro_existing_frames: int=_pose_frames.size()
    var metro_frame_requests: int=2*_pose_cars.size()+_pose_couplers.size()""")
    change(path,'        for bogie in record.bogies:\n            var frame: Transform3D=_pose_frame',"""        for bogie in record.bogies:
            metro_frame_requests+=1
            var frame: Transform3D=_pose_frame""")
    change(path,'        if record.node.global_transform!=pose: record.node.global_transform=pose\n\nfunc release_station',
           """        if record.node.global_transform!=pose:
            record.node.global_transform=pose
            MetroTrace.count("transform.coupler.writes")
    var metro_new_frames: int=_pose_frames.size()-metro_existing_frames
    MetroTrace.count("transform.route.samples",metro_new_frames)
    MetroTrace.count("transform.route.samples_reused",metro_frame_requests-metro_new_frames)

func release_station""")
    for prop,statement,condition,indent in [
        ("car","record.node.global_transform=pose","record.node.global_transform!=pose",'        '),
        ("bogie","bogie.root.global_transform=frame","bogie.root.global_transform!=frame",'            '),
        ("wheel","wheel.rotation=rotation","wheel.rotation!=rotation",'                ')]:
        change(path,indent+f'if {condition}: {statement}',
               indent+f'if {condition}:\n'+indent+f'    {statement}\n'+indent+f'    MetroTrace.count("transform.{prop}.writes")')

def hooks():
    placement()
    train()
    player = G+'player_controller.gd'
    change(player,'    var previous: Vector3=global_position',"""    var previous: Vector3=global_position
    var metro_motion:=Vector3.ZERO""")
    change(player,'        var target: Vector3=global_position+horizontal*delta',"""        var target: Vector3=global_position+horizontal*delta
        metro_motion=horizontal*delta""")
    change(player,'        move_and_slide()',"""        var metro_move_start: int = MetroTrace.begin()
        move_and_slide()
        MetroTrace.end("physics.player_move_slide",metro_move_start,1)""")
    change(player,'var movement_door_id:=-1','var movement_door_id:=-1\nvar _metro_handoff_start:=0')
    change(player,'    var view: Basis=eye.global_basis','    _metro_handoff_start=Time.get_ticks_usec()\n    var view: Basis=eye.global_basis')
    change(player,'    service.interaction.update_car_membership(previous)',"""    var metro_previous_car: String=current_car_id
    service.interaction.update_car_membership(previous)
    if metro_previous_car.is_empty()!=current_car_id.is_empty() and movement_door_id>=0:
        MetroTrace.player_transfer(metro_previous_car,current_car_id,movement_door_id,_metro_handoff_start,global_position)
    var metro_reason: String=movement_passage_reason if not movement_passage_reason.is_empty() else movement_area_reason
    MetroTrace.movement(self,metro_motion,previous,"collision_or_progress" if metro_reason.is_empty() else metro_reason)""")
    at_start(A+'main.gd','return_to_menu','MetroTrace.event("return_to_menu",{},true)')
    change(A+'main.gd','    metro_diag.event("failure", {"reason":reason})','    metro_diag.event("failure", {"reason":reason},true)')
    change(A+'pause_menu.gd','    _button(column,"Настройки",_settings)',
           '    _button(column,"Настройки",_settings)\n    _button(column,"Диагностический отчёт",MetroTrace.open_report)')
    at_start(A+'route_world.gd','_station_loaded','MetroTrace.watch_module(str(stations[index].module_id), station)')
    change(L+'line_passengers.gd','    push_warning("V106: "+str(_closure_fault))','    MetroTrace.event("door_clearance_fault",_closure_fault,true)\n    push_warning("V106: "+str(_closure_fault))')
    at_start(A+'route_world.gd','_station_unloading','MetroTrace.event("station_unloading",{"id":stations[index].module_id})')
    wrap('modules/tunnel_connector/metro_tunnel_connector.gd','prepare','station.connector')
    wait_transition = '        "started_at_ms":now,"train_z":distance,"speed_mps":speed}'
    change(L+'line_train.gd',wait_transition,
           wait_transition+'\n    MetroTrace.event("movement_resource_wait_changed",resource_wait_metrics(),true)')
    change('integration/unified_module_loader.gd','        parent.add_child(instance)',
           '        parent.add_child(instance)\n        MetroTrace.cost("module.attach",Time.get_ticks_usec()-attach_started)')
    at_start(G+'player_interaction.gd','_notice_bench_unavailable',
             'MetroTrace.alert("station_bench_unavailable",{"station":action.get("station",""),"seat_id":action.get("seat_id",-1),"reason":action.get("reason","")},1200)')
    at_start(L+'station_streamer.gd','_load_failed','MetroTrace.event("station_failed",{"index":index,"reason":message},true)')
    at_start('integration/unified_module_loader.gd','_set_state','MetroTrace.event("module_state",{"id":id,"state":state})')
    at_start('integration/unified_module_loader.gd','_failure','MetroTrace.event("module_error",{"id":id,"stage":stage,"code":code,"reason":reason,"dependency":dependency},true)')
    at_start(A+'route_session.gd','switch_role','MetroTrace.event("request_role",{"role":next_role})')
    at_start(A+'route_train.gd','_set_camera_mode','MetroTrace.event("request_camera",{"mode":mode})')
    at_start('audio/audio_system.gd','route_announcement','MetroTrace.event("announcement",{"station":station_id,"phase":phase,"direction":direction,"visit":visit_id})')
    at_start(G+'automatic_service.gd','_block','MetroTrace.alert("automatic_block",{"reason":reason})')
    at_start(L+'line_passengers.gd','record_alighter','MetroTrace.count("npc.alighted")')
    at_start(L+'line_passengers.gd','_deactivate_person','MetroTrace.count("npc.deactivation/"+str(person.state))')
    at_start(L+'line_passengers.gd','add_platform','MetroTrace.event("platform_population_requested",{"station":station.module_id,"expected":int(_line.layout.get("passengers_per_platform",platform_population))})')
    at_start(P+'passenger_boarding.gd','finish_boarding','MetroTrace.count("npc.boarded")')
    change(P+'passenger_navigation.gd','    for i in _obstacles_near(query):',"""    var metro_obstacles: Array=_obstacles_near(query)
    MetroTrace.count("navigation.segment.obstacle_candidates",metro_obstacles.size())
    for i in metro_obstacles:""")
    at_start('scripts/v33_door_controller.gd','request_side','MetroTrace.event("door_open_request",{"side":side,"speed_mps":speed_mps,"validated":validated})')
    at_start('scripts/v33_door_controller.gd','request_close','if target_open: MetroTrace.event("door_close_request")')
    change(G+'walk_lite.gd','                _queue_door_collision(portal)',"""                MetroTrace.count("door.collision_requests")
                MetroTrace.event("door_collision_deferred",{"id":door.id,"side":door.side,"car":str(car.name),"open":opened})
                _queue_door_collision(portal)""")
    change(G+'walk_lite.gd','        if blocker.disabled!=opened: blocker.disabled=opened',"""        if blocker.disabled!=opened:
            blocker.disabled=opened
            MetroTrace.count("door.collision_mutations")""")
    change(G+'walk_lite.gd','        if bridge.disabled==opened: bridge.disabled=not opened',"""        if bridge.disabled==opened:
            bridge.disabled=not opened
            MetroTrace.count("door.collision_mutations")""")
    wrap(G+'walk_lite.gd','_flush_door_collisions','door.collision_flush',
         before='var metro_portals: int = _door_updates.size()',units='metro_portals',
         extra='MetroTrace.peak("door.collision_queue_depth",metro_portals)')
    wrap(A+'route_world.gd','_flush_edge_apertures','door.station_edge_flush',
         before='var metro_edges: int = _edge_updates.size()',units='metro_edges',
         extra='MetroTrace.peak("door.station_edge_queue_depth",metro_edges)')
    change(A+'route_gangways.gd','    if a==link.last_a and b==link.last_b and width==link.last_width:',"""    if a==link.last_a and b==link.last_b and width==link.last_width:
        MetroTrace.count("gangways.pose_reused")""")
    change(A+'route_gangways.gd','    link.last_a=a','    MetroTrace.count("gangways.pose_solved")\n    link.last_a=a')
    change(L+'line_tunnel.gd','    if _guard_revision!=_base_revision or _guard_slots!=slots or _guard_extent!=extent:\n        _refresh_missing_guard_spans(slots,extent)',"""    if _guard_revision!=_base_revision or _guard_slots!=slots or _guard_extent!=extent:
        MetroTrace.count("tunnel.guard_recalculated")
        _refresh_missing_guard_spans(slots,extent)
    else:
        MetroTrace.count("tunnel.guard_reused")""")
    change(L+'line_tunnel.gd','        if body.collision_layer!=layer: body.collision_layer=layer',"""        if body.collision_layer!=layer:
            body.collision_layer=layer
            MetroTrace.count("tunnel.collision_layer_writes")
        else:
            MetroTrace.count("tunnel.collision_layer_skipped")""")

    specs = {
        A+'route_world.gd': {'_factory':'module.instantiate','_initialize_module':'module.initialize','_physics_process':'world.physics','ensure_depot':'depot.ensure'},
        A+'main.gd': {'_launch_route':'startup.route','_safe_spawn':'player.safe_spawn','request_walk_area':'player.walk_area','walking_area_ready':'player.walk_gate','_passage':'player.passage'},
        A+'route_streamer.gd': {'_load_station':'station.load','_prepare_service':'station.service','_dispose_station':'station.dispose'},
        A+'route_train.gd': {'_ready':'v106.ready_initial','_physics_process':'v106.physics_android','_update_camera':'v106.camera'},
        A+'route_interaction.gd': {'_passage':'player.passage_native'},
        A+'route_gangways.gd': {'prepare':'gangways.prepare','_physics_process':'gangways.physics','transfer':'gangways.transfer'},
        A+'route_passengers.gd': {'prepare_platform_people':'npc.prepare','_try_placement':'npc.placement','_placement_reason':'npc.placement_probe','body_clear':'npc.body_clear'},
        A+'route_npc_agent.gd': {'step':'npc.android_step'},
        G+'walk_lite.gd': {'prepare_region':'physics.prepare_region','prepare_train':'physics.prepare_train','update_doors':'physics.update_doors'},
        G+'automatic_service.gd': {'_physics_process':'automatic.physics','update_info':'automatic.informator'},
        G+'player_controller.gd': {'_physics_process':'player.physics','_step':'player.step'},
        L+'line_passengers.gd': {'add_platform':'npc.add_platform','update_service':'npc.service','_finish_exchange_if_due':'npc.finish_exchange','flow_position_clear':'npc.clearance','remove_platform':'npc.remove_platform'},
        L+'line_train.gd': {'_place_consist':'v106.pose_cars','_physics_process':'v106.physics_line'},
        L+'line_tunnel.gd': {'_process':'tunnel.update','sync_to_view':'tunnel.sync','approach_limit':'tunnel.guard','_prepare_pool':'tunnel.pool','_index_base':'tunnel.index'},
        'integration/unified_module_loader.gd': {'load_module':'loader.load','_load_resource':'loader.resource','release_module':'loader.release'},
        P+'passenger_manager.gd': {'_physics_process':'npc.tick'},
        P+'platform_waiting.gd': {'_offer_bench':'npc.bench'},
        P+'passenger_boarding.gd': {'_assign_one':'npc.queue_assign','_queue_point':'npc.queue_point','_recover':'npc.recover','_entry_path':'npc.entry_path','_exit_path':'npc.exit_path','_alighting_route':'npc.alighting_route'},
        P+'passenger_train_adapter.gd': {'select_platform':'door.select_platform','reserve':'npc.reserve_place'},
        P+'station_duty_service.gd': {'update':'duty.update','add_platform':'duty.create'},
        'scripts/v33_door_controller.gd': {'setup':'door.setup','_process':'door.animate'},
        'scripts/cab_v37.gd': {'initialize':'cab.initialize','_process':'cab.frame','_update_video':'cab.video','_update_instruments':'cab.instruments','command':'cab.command'},
        'audio/audio_system.gd': {'_process':'audio.frame'},
    }
    for path, spans in specs.items():
        for name,key in spans.items():
            suffix = ''
            if key=='player.passage':
                suffix = 'if not metro_result: MetroTrace.count("movement.passage_rejected")'
            if key=='door.select_platform':
                suffix = 'if metro_result==0: MetroTrace.count("door.no_eligible_portal")'
            wrap(path,name,key,extra=suffix)
    wrap(P+'passenger_boarding.gd','_recover_crossing','npc.crossing_recovery',
         extra='if metro_result: MetroTrace.alert("door_clearance_recovery",exchange_stats.get("last_recovery",{}),750)')
    wrap(P+'passenger_navigation.gd','route','navigation.route',units='obstacles.size()',
         extra='MetroTrace.count("navigation."+route_resolution)\nif not route_deferred: MetroTrace.count("navigation.no_path" if metro_result.is_empty() else "navigation.paths_found")\nif metro_elapsed>1900: MetroTrace.alert("navigation_call_over_budget",{"us":metro_elapsed,"obstacle_table":obstacles.size(),"neighbors":people.size()},4000)')
    wrap(P+'passenger_boarding.gd','update','npc.board_dispatch',units='_path_attempts',
         extra='if can_exchange and metro_elapsed>1900: MetroTrace.alert("boarding_dispatch_over_budget",{"us":metro_elapsed,"tasks":_path_attempts,"queued_groups":_pending.size()},4000)')
    for script in (ROOT/'modules/stations').glob('*/driver_mirrors.gd'):
        source = script.read_text()
        lines = source.splitlines(keepends=True)
        for i in range(len(lines)-1,-1,-1):
            if 'render_target_update_mode=SubViewport.UPDATE_ONCE' in lines[i].replace(' ',''):
                indent = lines[i][:len(lines[i])-len(lines[i].lstrip())]
                lines.insert(i,indent+'MetroTrace.count("mirror.viewport_update/'+script.parent.name+'")\n')
        if ''.join(lines)!=source:
            relative = script.relative_to(ROOT).as_posix()
            content(relative)
            save(relative,''.join(lines))

def provenance():
    def read(path):
        return json.loads(path.read_text())
    apk_bindings = ROOT/'integration/module_resource_bindings.json'
    bindings = read(apk_bindings)
    profile = read(ROOT/A/'build_profile.json')
    station_artifact = profile['prepared_resources']
    identity = profile['diagnostic_build']
    tunnel_path = ROOT/'modules/line/prebuilt/tunnels.json'
    tunnel_index = read(tunnel_path)
    stations = {}
    for station in profile['station_module_ids']:
        folder = ROOT/'generated/stations'/station
        receipt = read(folder/'receipt.json')
        scene = 'android.scn'
        record = {**receipt, "reused_artifact":station_artifact}
        if station in profile.get('render_stations',[]):
            record['render'] = read(folder/'render_receipt.json')
            scene = 'render.scn'
        stations[station] = {**record, "exported_scene":scene,
                             "android_scene_sha256":sha((folder/scene).read_bytes())}
    report = {
        'schema':2,
        'build':{'commit':os.environ['GITHUB_SHA'],'run_id':os.environ['GITHUB_RUN_ID'],
                 'versionCode':identity['version_code'],'version':identity['version_name'],
                 'package':identity['package'],'apk_file':identity['apk_file'],
                 'diagnostics_revision':identity['diagnostics_revision'],
                 'player_transfer_trace':'door-handoff/1','station_motion_trace':'station-motion/1',
                 'mirror_trace':'on-demand-reflections/1',
                 'baseline_game':identity['base_commit'],
                 'previous_diagnostics':identity['previous_commit'],
                 'previous_optimized_diagnostics':identity['previous_optimized_commit'],
                 'integration_chain':['452037f','9c812ef','e770274','e153927',identity['base_commit'],
                                      identity['previous_optimized_commit'],identity['rendering_commit'],
                                      identity['walking_commit'],identity['passenger_stability_commit'],
                                      identity['module_transition_commit'],identity['arrival_stability_commit'],
                                      identity['mirror_and_gameplay_commit'],identity['station_loading_commit'],os.environ['GITHUB_SHA']]},
        'registry':bindings, 'stations':stations,
        'tunnels':{'index_sha256':sha(tunnel_path.read_bytes()),
                   'archive_contract':tunnel_index['native_archive_contract'],
                   'archive_count':tunnel_index['native_archive_count']},
        'v106':read(ROOT/'train_runtime_selection.json'),
        'source_profiles':profile,
        'staged_export_scripts':{p.relative_to(ROOT).as_posix():sha(p.read_bytes()) for p in ROOT.rglob('*.gd')
                                 if '.godot' not in p.parts and 'android' not in p.relative_to(ROOT).parts},
        'diagnostic_rewrites':{name:{'staged_before':digest,'staged_after':sha((ROOT/name).read_bytes())} for name,digest in BEFORE.items()},
        'staging_recipe_sha256':{name:sha((SOURCE/name).read_bytes()) for name in (
            'stage.py','route_resources.py','train_resources.py','npc_resources.py','station_conversion.py','train_integration.py','diagnostic_stage.py','diagnostic_android/MetroReport.java')},
        'checkpoint_basis':{'prepared_station_artifact_id':17903965246,'apk_11506_run_id':51979631604,
                            'audit_commit':'6f38a9bcbcb254404df274bf11f5d79844c47d64'},
    }
    (ROOT/'diagnostic_provenance.json').write_text(json.dumps(report,ensure_ascii=False,separators=(',',':'))+'\n')

if __name__ == '__main__':
    hooks()
    provenance()
