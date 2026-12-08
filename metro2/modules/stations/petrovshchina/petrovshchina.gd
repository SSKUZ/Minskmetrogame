extends "res://modules/stations/petrovshchina/station_builder.gd"
## Пятроўшчына. All 56 owner photographs, 22 November 2026.
## Independent native meshes/MultiMeshes; V106 Station Base rail/platform datum.
const ART := "res://modules/stations/petrovshchina/art/"
var layout: Dictionary
var floor_stone: ShaderMaterial
var dark_stone: StandardMaterial3D
var wall_stone: StandardMaterial3D
var stair_stone: StandardMaterial3D
var seat_wood: ShaderMaterial
var cream: StandardMaterial3D
var blue: StandardMaterial3D
var roof_blue: StandardMaterial3D
var yellow: StandardMaterial3D
var seam: StandardMaterial3D
var truss_paint: StandardMaterial3D
var star_white: StandardMaterial3D
var star_blue: StandardMaterial3D
var name_mesh: ArrayMesh
var wall_panel: StandardMaterial3D
var parapet_glass: StandardMaterial3D
var stair_seam: StandardMaterial3D
var end_ivory: StandardMaterial3D
var end_gloss: StandardMaterial3D

func _ready() -> void:
    super._ready()
    begin_station()
    layout=JSON.parse_string(FileAccess.get_file_as_string(ART+"station_layout.json"))
    for child in get_children():
        if child is OmniLight3D:child.queue_free()
    floor_stone=ShaderMaterial.new();floor_stone.shader=preload("res://modules/stations/petrovshchina/worn_floor.gdshader")
    floor_stone.set_shader_parameter("stone",load(ART+"floor_clean.png"))
    dark_stone=_photo("dark_clean.png",Vector2(0.60,0.60),0.25)
    wall_stone=_photo("wall_clean.png",Vector2(0.45,0.45),0.34)
    wall_stone.emission_enabled=true;wall_stone.emission=Color("#ece7d9");wall_stone.emission_energy_multiplier=.10
    stair_stone=_photo("floor_clean.png",Vector2(0.60,0.60),0.36)
    stair_stone.emission_enabled=true;stair_stone.emission=Color("#e9e4d7");stair_stone.emission_energy_multiplier=.08
    seat_wood=ShaderMaterial.new();seat_wood.shader=preload("res://modules/stations/petrovshchina/natural_oak.gdshader")
    seat_wood.set_shader_parameter("wood",load(ART+"oak_clean.png"))
    cream=_material(Color("#e0ded1"),0.12,0.32)
    end_ivory=_material(Color("#e0ded1"),.30,.28)
    end_gloss=_material(Color("#657e91"),.35,.17)
    stair_seam=_material(Color("#d0cec5"),.0,.62)
    # Keep nearby fluorescent lights available to each floor section in Web Compatibility.
    floor_stone.set_meta("light_sector_length_m",float(layout.platform_lighting.render_sector_length_m))
    dark_stone.set_meta("light_sector_length_m",float(layout.platform_lighting.render_sector_length_m))
    wall_panel=_material(Color("#ece3ce"),0.0,0.29)
    parapet_glass=_material(Color(0.36,0.42,0.41,0.27),0.05,0.11)
    parapet_glass.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
    parapet_glass.cull_mode=BaseMaterial3D.CULL_DISABLED
    blue=_material(Color("#657e91"),0.35,0.32)
    roof_blue=_material(Color("#10192c"),0.32,0.44)
    yellow=_material(Color("#e5bd36"),0.0,0.62)
    seam=_material(Color("#9eaaa9"),0.65,0.36)
    truss_paint=_material(Color("#c3c2ae"),0.37,0.40)
    star_white=_emissive(Color("#c5e2ff"),3.0)
    star_blue=_emissive(Color("#183bff"),4.5)
    _platform();_walls();_vault();_trusses()
    for z in layout.bench_z_m:_bench(float(z))
    for stair in layout.stairs:_stairs(stair)
    _railway();_north_lift_corridor();_driver_mirrors();_portal_closure(-1.0);_portal_closure(1.0);_screens_and_access_points();_equipment();_anchors()
    _tz_integrity();_tz_clocks_and_stops()
    flush()

func _photo(file: String,scale_m: Vector2,roughness: float) -> StandardMaterial3D:
    var m=StandardMaterial3D.new();m.albedo_texture=load(ART+file);m.roughness=roughness
    m.uv1_triplanar=true;m.uv1_world_triplanar=true;m.uv1_triplanar_sharpness=8.0
    m.uv1_scale=Vector3(1.0/scale_m.x,1.0/scale_m.y,1.0/scale_m.x)
    m.texture_filter=BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
    return m

func _emissive(colour: Color,energy: float) -> StandardMaterial3D:
    var m=_material(colour,0.0,0.45);m.emission_enabled=true
    m.emission=colour;m.emission_energy_multiplier=energy
    return m

func _solid(size: Vector3,p: Vector3,mat: Material) -> void:
    box(size,p,mat)
    var body=StaticBody3D.new();body.name="ArchitectureCollision";body.position=p
    var shape=BoxShape3D.new();shape.size=size
    var collision=CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)

func _platform() -> void:
    _solid(Vector3(10,0.20,105),Vector3(CX,FY-0.10,MID),floor_stone)
    # A separate slab grid preserves joints without a repeating painted pattern.
    for row in range(175):
        for col in range(16):
            box(Vector3(0.5992,0.008,0.5992),Vector3(CX-4.8+(float(col)+0.5)*0.6,FY+0.008,ZA+(float(row)+0.5)*0.6),floor_stone)
    for side in [-1.0,1.0]:
        box(Vector3(0.27,0.014,105),Vector3(CX+side*4.865,FY+0.016,MID),floor_stone)
        box(Vector3(0.13,0.012,105),Vector3(CX+side*4.66,FY+0.025,MID),yellow)
        box(Vector3(0.25,0.012,105),Vector3(CX+side*4.44,FY+0.025,MID),dark_stone)
        for dx in [-0.09,-0.055,-0.02,0.02,0.055,0.09]:
            box(Vector3(0.006,0.004,105),Vector3(CX+side*4.44+float(dx),FY+0.034,MID),black)
    # Two longitudinal benches, each in a narrow rectangular stone border.
    var previous=ZA
    var half_length=3.45
    for value in layout.bench_z_m:
        var z=float(value)
        box(Vector3(0.36,0.012,z-half_length-previous),Vector3(CX,FY+0.024,(previous+z-half_length)*0.5),dark_stone)
        for side in [-1.0,1.0]:
            box(Vector3(2.42,0.012,0.32),Vector3(CX,FY+0.024,z+side*half_length),dark_stone)
            box(Vector3(0.32,0.012,half_length*2),Vector3(CX+side*1.05,FY+0.024,z),dark_stone)
        previous=z+half_length
    box(Vector3(0.36,0.012,ZB-previous),Vector3(CX,FY+0.024,(previous+ZB)*0.5),dark_stone)

func _walls() -> void:
    for side in [-1.0,1.0]:
        var x=CX+side*8.56
        _solid(Vector3(0.25,5.75,105),Vector3(x,2.875,MID),roof_blue)
        for i in range(126):
            var z=ZA+(float(i)+0.5)*105.0/126.0
            box(Vector3(0.10,1.20,0.829),Vector3(x-side*0.16,0.65,z),dark_stone)
            box(Vector3(0.12,2.20,0.825),Vector3(x-side*0.17,2.35,z),wall_panel)
            box(Vector3(0.12,0.58,0.825),Vector3(x-side*0.17,3.74,z),blue)
            box(Vector3(0.025,2.78,0.014),Vector3(x-side*0.24,2.64,z-0.4167),seam)
        for h in [0.65]:box(Vector3(0.012,0.004,105),Vector3(x-side*0.215,float(h),MID),black)
        box(Vector3(0.022,0.026,105),Vector3(x-side*0.25,4.05,MID),seam)
        # Thin service conduits above the cladding, as seen in 165939.
        for h in [4.21,4.28]:rod(Vector3(x-side*0.24,float(h),ZA),Vector3(x-side*0.24,float(h),ZB),0.014,black)
        for z in layout.name_z_m:_nameplate(Vector3(x-side*0.27,3.0885,float(z)),-side*PI/2.0)
        for z in layout.route_z_m:picture("wall_malinovka.svg" if side>0.0 else "wall_uruchye.svg",Vector2(4.45,0.964),Vector3(x-side*0.28,2.9718,float(z)),-side*PI/2.0,true)

func _vault_y(x: float) -> float:
    return float(layout.vault_apex_y_m)-(float(layout.vault_apex_y_m)-float(layout.vault_edge_y_m))*pow(x/float(layout.vault_half_width_m),2.0)

func _vault() -> void:
    # Shallow continuous dark-blue barrel; triangulation remains accessible for glTF.
    for i in range(48):
        var x0=-8.6+float(i)*17.2/48.0;var x1=-8.6+float(i+1)*17.2/48.0
        _tz_roof_strip(Vector3(CX+x0,_vault_y(x0),ZA),Vector3(CX+x1,_vault_y(x1),ZA),Vector3(CX+x1,_vault_y(x1),ZB),Vector3(CX+x0,_vault_y(x0),ZB),roof_blue)
    for z_index in range(76):
        var z=ZA+float(z_index)*1.4
        for j in range(24):
            var x0=-8.6+float(j)*17.2/24.0;var x1=-8.6+float(j+1)*17.2/24.0
            rod(Vector3(CX+x0,_vault_y(x0)-0.006,z),Vector3(CX+x1,_vault_y(x1)-0.006,z),0.003,black)
    for x_index in range(13):
        var x=-8.4+float(x_index)*1.4
        rod(Vector3(CX+x,_vault_y(x)-0.008,ZA),Vector3(CX+x,_vault_y(x)-0.008,ZB),0.003,black)
    var random=RandomNumberGenerator.new();random.seed=int(layout.star_seed)
    for i in range(int(layout.star_count)):
        var x=random.randf_range(-7.9,7.9);var z=random.randf_range(ZA+0.35,ZB-0.35)
        var p=Vector3(CX+x,_vault_y(x)-0.035,z)
        var cobalt=random.randf()<float(layout.owner_finish.blue_star_fraction);var r=random.randf_range(0.009,0.019)
        sphere(Vector3(r*2,0.013,r*2),p,star_blue if cobalt else star_white)
        cylinder(r*1.8,0.006,p+Vector3(0,0.01,0),metal)
    # Different photographed finishes at the two ends: lift=-Z blue, opposite ivory.
    for end in [ZA+2.6,ZB-2.6]:
        _ribbed_end(float(end),float(end)<MID)
        var z=float(end)+(-1.9 if float(end)<MID else 1.9)
        box(Vector3(17.2,0.15,3.8),Vector3(CX,5.43,z),cream)
        for j in range(64):box(Vector3(17.15,0.007,0.007),Vector3(CX,5.348,z-1.88+float(j)*0.06),seam)
        for offset in [-1.1,0.0,1.1]:_strip(Vector3(CX-7.6,5.30,z+float(offset)),Vector3(CX+7.6,5.30,z+float(offset)),0.07)

func _strip(a: Vector3,b: Vector3,width: float) -> void:
    var length=a.distance_to(b);var direction=(b-a).normalized()
    var basis=Basis(Vector3.UP,atan2(direction.x,direction.z))
    var count=maxi(1,int(ceilf(length/1.50)));var pitch=length/float(count)
    for i in range(count):
        var p=a+direction*(float(i)+0.5)*pitch
        box(Vector3(width+0.055,0.082,pitch-0.018),p+Vector3(0,0.025,0),truss_paint,basis)
        box(Vector3(width,0.035,maxf(0.02,pitch-0.13)),p,glow,basis)
        for dz in [-0.5,0.5]:box(Vector3(width+0.07,0.10,0.035),p+direction*(float(dz)*(pitch-0.15)),truss_paint,basis)

func _lamp(p: Vector3,energy: float,radius: float) -> void:
    var light=OmniLight3D.new();light.name="TrussFluorescentFill";light.position=p
    light.light_color=Color(1.0,0.975,0.90);light.light_energy=energy;light.omni_range=radius
    light.omni_attenuation=1.15;light.shadow_enabled=false;add_child(light)

func _platform_downlight(p: Vector3) -> void:
    var settings: Dictionary=layout.platform_lighting
    var light=SpotLight3D.new();light.name="PlatformFluorescentDownlight";light.position=p
    # Godot spotlights face local -Z; -pi/2 about X points them vertically down.
    light.rotation.x=-PI/2.0
    light.light_color=Color(str(settings.colour_srgb))
    light.light_energy=float(settings.energy)
    light.spot_range=float(settings.range_m)
    light.spot_angle=float(settings.half_angle_degrees)
    light.spot_attenuation=float(settings.distance_attenuation)
    light.spot_angle_attenuation=float(settings.edge_attenuation)
    light.shadow_enabled=false
    add_child(light)

func _trusses() -> void:
    var z0=ZA+3.0;var z1=ZB-3.0;var pitch=float(layout.truss_bay_length_m)
    var count=int(ceilf((z1-z0)/pitch));pitch=(z1-z0)/float(count)
    for offset in layout.truss_centres_relative_x_m:
        var x=CX+float(offset);var y0=float(layout.truss_bottom_y_m);var y1=float(layout.truss_top_y_m)
        for dx in [-0.78,0.78]:
            for h in [y0,y1]:rod(Vector3(x+float(dx),float(h),z0),Vector3(x+float(dx),float(h),z1),0.023,truss_paint)
        var side: float=signf(float(offset))
        # Original inside light row: same fixtures, location and small joints.
        _strip(Vector3(x-side*.438,y0-.12,z0),Vector3(x-side*.438,y0-.12,z1),.16)
        # Intermediate row is sparse clusters, not another continuous line.
        for group in range(6):
            var centre_z: float=lerpf(z0+4.0,z1-4.0,float(group)/5.0)
            var panels: int=2 if group in [0,5] else 3
            for panel in range(panels):
                _light_panel(Vector3(x+side*.438,y0-.12,centre_z+(float(panel)-float(panels-1)*.5)*1.45),1.20,.16)
        for i in range(count+1):
            var z=z0+float(i)*pitch
            for h in [y0,y1]:rod(Vector3(x-0.78,float(h),z),Vector3(x+0.78,float(h),z),0.019,truss_paint)
            for dx in [-0.78,0.78]:
                rod(Vector3(x+float(dx),y0,z),Vector3(x+float(dx),y1,z),0.018,truss_paint)
                sphere(Vector3(0.092,0.092,0.092),Vector3(x+float(dx),y0,z),truss_paint)
                if i<count:
                    rod(Vector3(x+float(dx),y0,z),Vector3(x+float(dx),y1,z+pitch),0.016,truss_paint)
                    rod(Vector3(x+float(dx),y1,z),Vector3(x+float(dx),y0,z+pitch),0.016,truss_paint)
            if i<count:
                rod(Vector3(x-0.78,y1,z),Vector3(x+0.78,y1,z+pitch),0.014,truss_paint)
                rod(Vector3(x+0.78,y0,z),Vector3(x-0.78,y0,z+pitch),0.014,truss_paint)
            if i%4==0:
                for dx in [-0.78,0.78]:rod(Vector3(x+float(dx),y1,z),Vector3(x+float(dx),_vault_y(float(offset)+float(dx)),z),0.013,metal)
        # Ribbed blue fascia below the outer chord carries real bilingual exit boards.
        var outer=x+signf(float(offset))*0.85
        box(Vector3(0.15,0.43,z1-z0),Vector3(outer,5.19,(z0+z1)*0.5),blue)
        for h in [5.01,5.10,5.19,5.28,5.37]:box(Vector3(0.17,0.009,z1-z0),Vector3(outer,float(h),(z0+z1)*0.5),roof_blue)
        # Fascia row: 1.2m lenses separated by .6m dark gaps (half a lens).
        for panel in range(floori((z1-z0)/1.8)):
            _light_panel(Vector3(outer,4.94,z0+.6+float(panel)*1.8),1.20,.085)
        # Alternate street exits and route directions; each physical track has its own diagram.
        for z in layout.name_z_m:
            var route_file="fascia_malinovka.svg" if float(offset)>0.0 else "fascia_uruchye.svg"
            var route_width=2.70 if float(offset)>0.0 else 4.60
            _fascia_board(route_file,Vector2(route_width,0.57),Vector3(outer-signf(float(offset))*0.13,5.20,float(z)),-signf(float(offset))*PI/2.0)
        for z in layout.route_z_m:
            var north=float(z)<MID
            var right_arrow=(float(offset)<0.0)==north
            var file=("street_north_" if north else "street_south_")+("right.svg" if right_arrow else "left.svg")
            _fascia_board(file,Vector2(4.60,0.57),Vector3(outer-signf(float(offset))*0.13,5.20,float(z)),-signf(float(offset))*PI/2.0)
        for i in range(10):
            var light_z=lerpf(z0+1.0,z1-1.0,float(i)/9.0)
            _platform_downlight(Vector3(CX+signf(float(offset))*3.25,4.95,light_z))

func _bench(z: float) -> void:
    # Long axis is station Z. Ten 0.54 m oak sections on a continuous rolled steel plinth.
    var length=float(layout.bench_seats)*0.54
    var stainless=_material(Color("#cbd0d0"),.72,.24)
    var profile=PackedVector2Array([Vector2(CX-0.53,FY+0.035),Vector2(CX+0.53,FY+0.035),Vector2(CX+0.53,FY+0.085),Vector2(CX+0.46,FY+0.13),Vector2(CX+0.43,FY+0.20),Vector2(CX+0.47,FY+0.41),Vector2(CX-0.47,FY+0.41),Vector2(CX-0.43,FY+0.20),Vector2(CX-0.46,FY+0.13),Vector2(CX-0.53,FY+0.085)])
    extrusion(profile,z-length*0.5+0.025,z+length*0.5-0.025,stainless)
    for i in range(int(layout.bench_seats)):
        var zz=z-length*0.5+(float(i)+0.5)*0.54
        for j in range(24):
            var a=-PI/2.0+float(j)*PI/24.0;var b=-PI/2.0+float(j+1)*PI/24.0
            var x0=CX+0.54*sin(a);var x1=CX+0.54*sin(b)
            var y0=FY+0.47+0.035*cos(a);var y1=FY+0.47+0.035*cos(b)
            quad(Vector3(x0,y0,zz-0.263),Vector3(x0,y0,zz+0.263),Vector3(x1,y1,zz+0.263),Vector3(x1,y1,zz-0.263),seat_wood,Vector3.UP)
            for end in [-1.0,1.0]:
                var edge=zz+end*0.263
                quad(Vector3(x0,y0,edge),Vector3(x1,y1,edge),Vector3(x1,y1-0.055,edge),Vector3(x0,y0-0.055,edge),seat_wood,Vector3(0,0,end))
        for side in [-1.0,1.0]:
            box(Vector3(0.045,0.055,0.526),Vector3(CX+side*0.517,FY+0.446,zz),seat_wood)
            _point("Seat_%d_%d_%d" % [int(z*10),i,int(side)],Vector3(CX+side*0.22,FY+0.51,zz),"seat",side*PI/2.0)
    for i in range(1,int(layout.bench_seats)):
        var zz=z-length*0.5+float(i)*0.54
        for j in range(24):
            var a=-PI/2.0+float(j)*PI/24.0;var b=-PI/2.0+float(j+1)*PI/24.0
            quad(Vector3(CX+0.543*sin(a),FY+0.474+0.035*cos(a),zz-0.010),Vector3(CX+0.543*sin(a),FY+0.474+0.035*cos(a),zz+0.010),Vector3(CX+0.543*sin(b),FY+0.474+0.035*cos(b),zz+0.010),Vector3(CX+0.543*sin(b),FY+0.474+0.035*cos(b),zz-0.010),stainless,Vector3.UP)
        for side in [-1.0,1.0]:box(Vector3(0.020,0.065,0.020),Vector3(CX+side*0.54,FY+0.445,zz),stainless)
    var body=StaticBody3D.new();body.name="LongitudinalBenchCollision";body.position=Vector3(CX,FY+0.25,z)
    var shape=BoxShape3D.new();shape.size=Vector3(1.08,0.50,length)
    var collision=CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)

func _stairs(data: Dictionary) -> void:
    var centre=CX+float(data.get("centre_offset_x_m",0.0))
    var direction=float(data.direction);var start=float(data.start_z_m);var width=float(layout.stair_width_m)
    var run=float(layout.stair_run_m);var rise=float(layout.stair_rise_m);var landing=float(layout.stair_landing_m)
    var upper=FY+float(layout.stairs_per_end)*rise
    for i in range(int(layout.stairs_per_end)):
        var h=float(i+1)*rise;var z=start+direction*(float(i)*run+(landing if i>=15 else 0.0))
        _solid(Vector3(width,h,run+0.006),Vector3(centre,FY+h*0.5,z),stair_stone)
        box(Vector3(width,0.014,0.065),Vector3(centre,FY+h+0.012,z-direction*0.13),yellow if i in [0,14,15,29] else metal)
        # Three marked zones: bottom, both landing edges, and top, as photographed.
        if i in [0,14,15,29]:
            box(Vector3(width-0.04,0.09,0.012),Vector3(centre,FY+h-0.045,z-direction*(run*0.5+0.009)),yellow)
        for dz in [-0.10,-0.065,-0.03]:box(Vector3(width-0.25,0.003,0.006),Vector3(centre,FY+h+0.004,z+direction*float(dz)),dark_stone)
    var mid=start+direction*(14.5*run+landing*0.5)
    _solid(Vector3(width,0.20,landing),Vector3(centre,FY+15.0*rise-0.1,mid),stair_stone)
    var finish=start+direction*(29.5*run+landing)
    _solid(Vector3(width,0.20,4.0),Vector3(centre,upper-0.1,finish+direction*2.0),floor_stone)
    for side in [-1.0,1.0]:
        var x=centre+side*(width*0.5+0.16)
        _solid(Vector3(0.32,7.3,14.5),Vector3(x,FY+3.65,start+direction*6.3),wall_stone)
        for j in range(32):box(Vector3(.014,7.1,.002),Vector3(x-side*.17,FY+3.55,start-direction*.8+direction*float(j)*.45),stair_seam)
        for j in range(16):box(Vector3(.014,.002,14.4),Vector3(x-side*.17,FY+float(j)*.45,start+direction*6.3),stair_seam)
        # Dark triangular stair skirting follows the actual flights and level landing.
        var points=[Vector2(start-direction*0.25,FY),Vector2(start-direction*0.25,FY+0.22),Vector2(start+direction*14.5*run,FY+15.0*rise+0.22),Vector2(start+direction*(14.5*run+landing),FY+15.0*rise+0.22),Vector2(finish,upper+0.22),Vector2(finish+direction*4.0,upper+0.22),Vector2(finish+direction*4.0,FY)]
        for i in range(1,points.size()-1):triangle(Vector3(x-side*0.18,points[0].y,points[0].x),Vector3(x-side*0.18,points[i].y,points[i].x),Vector3(x-side*0.18,points[i+1].y,points[i+1].x),dark_stone,Vector3(-side,0,0))
        for h in [0.70,1.0]:
            var xx=x-side*0.27
            var a=Vector3(xx,FY+float(h),start-direction*0.25)
            var b=Vector3(xx,FY+15.0*rise+float(h),start+direction*14.5*run)
            var c=Vector3(xx,b.y,start+direction*(14.5*run+landing))
            var d=Vector3(xx,upper+float(h),finish)
            rod(a,b,0.025,metal);rod(b,c,0.025,metal);rod(c,d,0.025,metal)
            rod(d,d+Vector3(0,0,direction*3.4),0.025,metal)
            for p in [a,b,c,d]:rod(p,p+Vector3(side*0.10,-0.08,0),0.012,metal)
        # Sky-blue cladding from each tread/landing to the existing top above the handrail.
        var band=[Vector2(start-direction*.25,FY),Vector2(start+direction*14.5*run,FY+15.0*rise),Vector2(start+direction*(14.5*run+landing),FY+15.0*rise),Vector2(finish,upper),Vector2(finish+direction*3.4,upper)]
        for j in range(band.size()-1):
            var a: Vector2=band[j];var b: Vector2=band[j+1]
            quad(Vector3(x-side*.185,a.y,a.x),Vector3(x-side*.185,b.y,b.x),Vector3(x-side*.185,b.y+1.30,b.x),Vector3(x-side*.185,a.y+1.30,a.x),blue,Vector3(-side,0,0))
        var sign_z=start-direction*0.2
        picture("no_smoking.svg",Vector2(0.22,0.22),Vector3(x-side*0.18,FY+2.45,sign_z),-side*PI/2.0)
        picture("free_wifi.svg",Vector2(0.29,0.16),Vector3(x-side*0.18,FY+1.7,sign_z),-side*PI/2.0)
    # Vestibule ceiling rises above the stairs; no slab crosses the upper flight.
    box(Vector3(width,0.18,12),Vector3(centre,upper+2.65,start+direction*7.0),cream)
    for i in range(4):
        var z=start+direction*(3.0+float(i)*2.5)
        _strip(Vector3(centre-3.05,upper+2.51,z),Vector3(centre+3.05,upper+2.51,z),0.08)
        _lamp(Vector3(centre,upper+2.25,z),1.1,7.0)
    _exit_board("head_exit.svg" if direction<0.0 else "tail_exit.svg",start,centre,direction)
    _point("StairApproach"+str(int(direction)),Vector3(centre,FY,start-direction*0.8),"waypoint")
    _point("UpperLanding"+str(int(direction)),Vector3(centre,upper,finish+direction),"waypoint")

func _nameplate(p: Vector3,yaw: float) -> void:
    if name_mesh==null:
        var data: Dictionary=JSON.parse_string(FileAccess.get_file_as_string(ART+"name_relief.json"))
        var nx=int(data.width);var ny=int(data.height);var values: Array=data["values"]
        var size=Vector2(3.65,0.523);var depth=float(data.depth_m)
        var st=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
        for y in range(ny-1):
            for x in range(nx-1):
                for d in [Vector2i(0,0),Vector2i(1,0),Vector2i(1,1),Vector2i(0,0),Vector2i(1,1),Vector2i(0,1)]:
                    var ix=x+d.x;var iy=y+d.y;var u=float(ix)/float(nx-1);var v=float(iy)/float(ny-1)
                    var dx=(float(values[iy*nx+mini(ix+1,nx-1)])-float(values[iy*nx+maxi(ix-1,0)]))*depth*float(nx)/size.x
                    var dy=(float(values[mini(iy+1,ny-1)*nx+ix])-float(values[maxi(iy-1,0)*nx+ix]))*depth*float(ny)/size.y
                    st.set_normal(Vector3(-dx,dy,1).normalized());st.set_uv(Vector2(u,v))
                    st.add_vertex(Vector3((u-0.5)*size.x,(0.5-v)*size.y,float(values[iy*nx+ix])*depth))
        st.generate_tangents();st.index();name_mesh=st.commit()
        var mat=StandardMaterial3D.new();mat.albedo_texture=load(ART+"nameplate.png")
        mat.metallic=0.55;mat.roughness=0.38;mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
        mat.cull_mode=BaseMaterial3D.CULL_DISABLED;name_mesh.surface_set_material(0,mat)
    var node=MeshInstance3D.new();node.name="RaisedПЯТРОЎШЧЫНА";node.mesh=name_mesh
    node.position=p;node.rotation.y=yaw;add_child(node)

func _railway() -> void:
    var detail=preload("res://modules/stations/petrovshchina/track_detail.gd").new()
    detail.name="StationBaseDetailedTracks";detail.start_z=track_min_z;detail.finish_z=track_max_z;add_child(detail)
    for direction in [-1.0,1.0]:
        var end=ZA if direction<0.0 else ZB
        for tx in [0.992,-11.732]:
            var centre=float(tx)
            _solid(Vector3(3.88,.20,10.0),Vector3(centre,TZ_PORTAL_TOP+.10,end+direction*5.0),wall_stone)
            for side in [-1.0,1.0]:
                for h in [0.8,1.1,1.45,1.85]:rod(Vector3(centre+side*1.80,float(h),end),Vector3(centre+side*1.80,float(h),end+direction*10.0),0.022,black)
                for j in range(13):box(Vector3(0.02,1.2,0.05),Vector3(centre+side*1.82,1.4,end+direction*(float(j)+0.5)*0.75),metal)
            for j in range(14):
                var z=end+direction*(float(j)+0.5)*0.7
                rod(Vector3(centre-1.91,2.64,z),Vector3(centre-1.91,0.25,z),0.025,black)
                rod(Vector3(centre+1.91,2.64,z),Vector3(centre+1.91,0.25,z),0.025,black)

func _equipment() -> void:
    for direction in [-1.0,1.0]:
        var z=float(layout.stairs[0].start_z_m)+1.2 if direction<0.0 else (ZB-1.0)
        for side in [-1.0,1.0]:
            var p=Vector3(CX+side*3.05,5.15,z)
            box(Vector3(0.20,0.15,0.33),p,cream)
            sphere(Vector3(0.09,0.07,0.03),p+Vector3(0,-0.015,-direction*0.18),black)
            box(Vector3(0.27,0.33,0.20),p+Vector3(side*0.18,-0.32,0),metal)
        var cabinet=Vector3(CX-(4.26 if direction<0.0 else 3.79),FY+0.65,z)
        box(Vector3(0.68,1.3,0.22),cabinet,_material(Color("#a61f24"),0.25,0.36))
        rod(cabinet+Vector3(0.22,-0.08,-direction*0.13),cabinet+Vector3(0.22,0.10,-direction*0.13),0.012,metal)
    var infrastructure=get_node("StationInfrastructure")
    for child in infrastructure.get_children():
        if child is Node3D and "Portal" in str(child.name):child.position.y=4.74
    var head_clock=infrastructure.get_node_or_null("Track1Portal1Clock") as Node3D
    if head_clock!=null:head_clock.position.y=4.97

func _point(label: String,p: Vector3,role: String,yaw: float=0.0) -> void:
    var node=Marker3D.new();node.name=label;node.position=p;node.rotation.y=yaw
    node.set_meta("portable_role",role);get_node("PassengerAnchors").add_child(node)

func _anchors() -> void:
    for side in [-1.0,1.0]:
        var tx=0.992 if side>0 else -11.732
        _point("V106StopTrack"+str(1 if side>0 else 2),Vector3(tx,0,STOP_Z),"stop")
        for z in [0.0,12.0,24.0,36.0,48.0,60.0,72.0,84.0]:
            _point("Waiting_%s_%s" % [str(side),str(z)],Vector3(CX+side*3.9,FY,float(z)),"waiting")

# Single lift corridor retained at the negative-Z departure end.
func _north_lift_corridor() -> void:
    var data: Dictionary=layout.malinovka_head
    var front=float(data.corridor_front_z_m);var back=float(data.corridor_back_z_m)
    var length=front-back;var middle=(front+back)*0.5
    var x=CX+float(data.corridor_centre_offset_x_m)
    var height=float(data.corridor_clear_height_m)
    var ribbed=_material(Color("#b9b8ac"),0.38,0.34)
    # The existing shifted stair wall is the full-height separating wall on the left.
    # New surfaces sit beyond it, rather than sharing its face and causing flicker.
    _solid(Vector3(1.30,0.20,length+0.12),Vector3(x+0.01,FY-0.10,middle),floor_stone)
    _solid(Vector3(0.10,height,length),Vector3(CX+4.37,FY+height*0.5,middle),ribbed)
    _solid(Vector3(1.30,0.16,length+0.12),Vector3(x+0.01,FY+height+0.08,middle),cream)
    for side in [-1.0,1.0]:
        _solid(Vector3(.15,height,.18),Vector3(x+.01+side*.575,FY+height*.5,back-.09),wall_stone)
    _solid(Vector3(1.0,height-2.38,.18),Vector3(x+.01,FY+(height+2.38)*.5,back-.09),wall_stone)
    box(Vector3(0.012,height,length),Vector3(CX+3.128,FY+height*0.5,middle),ribbed)
    for i in range(int(ceilf(length/0.055))+1):
        var z=back+float(i)*0.055
        if z>front:break
        for offset in [3.14,4.315]:
            box(Vector3(0.008,height-0.04,0.009),Vector3(CX+float(offset),FY+height*0.5,z),seam)
    var header_bottom=FY+height+0.15
    _solid(Vector3(1.30,5.35-header_bottom,0.16),Vector3(x+0.01,(5.35+header_bottom)*0.5,front-0.08),cream)
    # Two continuous stainless rails on both sides, with returned ends and wall brackets.
    for side in [-1.0,1.0]:
        var rail_x=x+side*0.51
        for h in [0.70,0.95]:
            var a=Vector3(rail_x,FY+float(h),front-0.15)
            var b=Vector3(rail_x,FY+float(h),back+0.55)
            rod(a,b,0.022,metal)
            for end in [a,b]:rod(end,end+Vector3(side*0.075,0,0),0.022,metal)
            for i in range(5):
                var z=lerpf(front-0.3,back+0.65,float(i)/4.0)
                rod(Vector3(rail_x,FY+float(h),z),Vector3(rail_x+side*0.07,FY+float(h)-0.07,z),0.010,metal)
    # A recessed static lift door is at the far end of an actually walkable passage.
    box(Vector3(1.12,2.38,0.05),Vector3(x,FY+1.19,back+0.03),seam)
    box(Vector3(0.99,2.23,0.055),Vector3(x,FY+1.135,back+0.065),black)
    for side in [-1.0,1.0]:
        box(Vector3(0.475,2.18,0.035),Vector3(x+side*0.24,FY+1.13,back+0.112),metal)
    box(Vector3(0.08,0.20,0.025),Vector3(x+0.57,FY+1.12,back+0.115),black)
    sphere(Vector3(0.025,0.025,0.013),Vector3(x+0.57,FY+1.12,back+0.136),star_blue)
    box(Vector3(1.25,0.045,0.10),Vector3(x,FY+0.018,back+0.18),metal)
    # Single front-facing corridor sign; no duplicate lift entrance at the far station end.
    box(Vector3(1.19,0.50,0.06),Vector3(x,FY+2.73,front-0.05),metal)
    picture("head_lift.svg",Vector2(1.13,0.44),Vector3(x,FY+2.73,front-0.014),0.0)
    for dx in [-0.40,0.40]:rod(Vector3(x+float(dx),FY+2.98,front-0.05),Vector3(x+float(dx),FY+height,front-0.05),0.013,metal)
    _strip(Vector3(x,FY+height-0.08,back+0.35),Vector3(x,FY+height-0.08,front-0.25),0.07)
    _lamp(Vector3(x,FY+height-0.25,middle),0.65,4.8)
    _point("MalinovkaHeadLiftEntry",Vector3(x,FY,front+0.4),"waypoint")
    _point("MalinovkaHeadLiftDoor",Vector3(x,FY,back+0.65),"waypoint")
    _lift_cabin(x,back)

func _light_panel(p: Vector3,length: float,width: float) -> void:
    box(Vector3(width+.045,.06,length),p+Vector3(0,.045,0),truss_paint)
    box(Vector3(width,.025,length-.025),p,glow)

func _end_quad(st: SurfaceTool,a: Vector3,b: Vector3,c: Vector3,d: Vector3,hint: Vector3) -> void:
    var normal: Vector3=(b-a).cross(c-a).normalized()
    var reverse: bool=normal.dot(hint)<0.0
    if reverse:normal=-normal
    for v in ([a,b,c,a,c,d] if reverse else [a,c,b,a,d,c]):
        st.set_normal(normal);st.set_uv(Vector2((v.x+8.6)/17.2,(7.25-v.y)/1.77))
        st.add_vertex(v-Vector3(0,6.365,0))

func _ribbed_end(end: float,lift_end: bool) -> void:
    var direction: float=1.0 if lift_end else -1.0
    var finish: StandardMaterial3D=end_gloss if lift_end else end_ivory
    var st:=SurfaceTool.new();st.begin(Mesh.PRIMITIVE_TRIANGLES)
    var recess:=SurfaceTool.new();recess.begin(Mesh.PRIMITIVE_TRIANGLES)
    for i in range(48):
        var x0: float=-8.6+float(i)*17.2/48.0;var x1: float=-8.6+float(i+1)*17.2/48.0
        _end_quad(recess,Vector3(x0,5.48,0),Vector3(x1,5.48,0),Vector3(x1,_vault_y(x1),0),Vector3(x0,_vault_y(x0),0),Vector3(0,0,direction))
    # Native raised slats and recessed joints share one continuous reflection UV map.
    for i in range(24):
        var lo: float=5.48+float(i)*.075;var hi: float=minf(7.25,lo+.061)
        if hi<=lo:continue
        var half: float=8.6*sqrt(maxf(0.0,(7.25-hi)/1.45))
        var a:=Vector3(-half,lo,direction*.035);var b:=Vector3(half,lo,direction*.035)
        var c:=Vector3(half,hi,direction*.035);var d:=Vector3(-half,hi,direction*.035)
        var back:=Vector3(0,0,-direction*.035)
        _end_quad(st,a,b,c,d,Vector3(0,0,direction))
        _end_quad(st,a,a+back,b+back,b,Vector3.DOWN)
        _end_quad(st,d,c,c+back,d+back,Vector3.UP)
        _end_quad(st,a,d,d+back,a+back,Vector3.LEFT)
        _end_quad(st,b,b+back,c+back,c,Vector3.RIGHT)
    var mesh: ArrayMesh=st.commit();mesh.surface_set_material(0,finish)
    recess.commit(mesh)
    mesh.surface_set_material(1,_material(Color("#253a50") if lift_end else Color("#78766b"),.0,.62))
    var node:=MeshInstance3D.new();node.name="BlueRibbedLiftEnd" if lift_end else "IvoryRibbedOppositeEnd"
    node.mesh=mesh;node.position=Vector3(CX,6.365,end)
    if lift_end:
        node.set_script(preload("res://modules/stations/petrovshchina/end_reflection.gd"))
        node.set_meta("mirror_size",Vector2(17.2,1.77))
    add_child(node)

func _lift_cabin(x: float,front: float) -> void:
    var depth: float=2.15;var width: float=1.20;var height: float=2.45
    var back: float=front-depth;var mid: float=(front+back)*.5
    _solid(Vector3(width,.16,depth),Vector3(x,FY-.08,mid),floor_stone)
    _solid(Vector3(width,.10,depth),Vector3(x,FY+height+.05,mid),cream)
    for side in [-1.0,1.0]:
        _solid(Vector3(.08,height,depth),Vector3(x+side*(width*.5-.04),FY+height*.5,mid),cream)
        rod(Vector3(x+side*.49,FY+.95,front-.22),Vector3(x+side*.49,FY+.95,back+.20),.025,metal)
    _solid(Vector3(width,height,.10),Vector3(x,FY+height*.5,back-.05),cream)
    picture("lift_graffiti_03.png",Vector2(1.0,.84),Vector3(x,FY+1.45,back+.012),0,true)
    box(Vector3(.68,.025,1.20),Vector3(x,FY+height-.035,mid),glow)
    _lamp(Vector3(x,FY+height-.20,mid),.85,2.6)
    _point("SecretLiftCabin",Vector3(x,FY,mid),"waypoint")

func _exit_board(file: String,start: float,centre: float,direction: float) -> void:
    var z=start-direction*0.80
    var p=Vector3(centre,4.62,z)
    box(Vector3(5.43,0.73,0.09),p,metal)
    for face in [-1.0,1.0]:
        picture(file,Vector2(5.33,0.63),p+Vector3(0,0,face*0.052),0.0 if face>0.0 else PI)
    for dx in [-2.20,2.20]:
        box(Vector3(0.045,0.375,0.055),Vector3(centre+float(dx),5.1725,z),metal)

func _rounded_north_guard(a: Vector3,b: Vector3) -> void:
    # Rounded stainless top corners, one middle rail, open infill as in the owner close-ups.
    var axis=(b-a).normalized();var r=0.11;var h=1.02
    var left=a+Vector3(0,h-r,0);var right=b+Vector3(0,h-r,0)
    rod(a,left,0.025,metal);rod(b,right,0.025,metal)
    for i in range(8):
        var u=float(i)*PI/16.0;var v=float(i+1)*PI/16.0
        rod(left+axis*r*(1.0-cos(u))+Vector3.UP*r*sin(u),left+axis*r*(1.0-cos(v))+Vector3.UP*r*sin(v),0.025,metal)
        rod(right-axis*r*(1.0-cos(u))+Vector3.UP*r*sin(u),right-axis*r*(1.0-cos(v))+Vector3.UP*r*sin(v),0.025,metal)
    rod(a+axis*r+Vector3.UP*h,b-axis*r+Vector3.UP*h,0.025,metal)
    rod(a+Vector3.UP*0.48,b+Vector3.UP*0.48,0.020,metal)
    for end in [a,b]:cylinder(0.07,0.028,end+Vector3(0,0.014,0),metal)

func _driver_mirrors() -> void:
    for data in layout.driver_mirrors:
        _driver_mirror(data)
    for direction in [-1.0,1.0]:_end_parapets(direction)

func _driver_mirror(data: Dictionary) -> void:
    var root=Node3D.new();root.name=str(data.name)
    root.position=Vector3(float(data.x_m),FY+1.82,float(data.z_m))
    var side: float=1.0 if int(data.engine_track)==1 else -1.0
    root.position.z=_head_mirror_z(side)
    _tz_aim_mirror(root,side)
    root.set_meta("engine_track",int(data.engine_track));root.set_meta("departure_axis",str(data.departure_axis))
    add_child(root)
    var surface=MeshInstance3D.new();surface.name="ReflectingSurface"
    surface.set_script(preload("res://modules/stations/petrovshchina/driver_mirrors.gd"))
    var mesh=QuadMesh.new();mesh.size=Vector2(0.50,2.64)
    surface.mesh=mesh;surface.position.z=0.034;surface.set_meta("mirror_size",mesh.size)
    root.add_child(surface)
    var previous=construction_transform;construction_transform=previous*root.transform
    box(Vector3(0.56,2.72,0.05),Vector3.ZERO,metal)
    var outline: Array[Vector3]=[]
    for corner in range(4):
        var centre=Vector2(0.22*(1.0 if corner in [0,3] else -1.0),1.30*(1.0 if corner in [0,1] else -1.0))
        for i in range(9):
            var a=float(corner)*PI/2.0+float(i)*PI/16.0
            outline.append(Vector3(centre.x+0.06*cos(a),centre.y+0.06*sin(a),0.039))
    for i in range(outline.size()):rod(outline[i],outline[(i+1)%outline.size()],0.013,metal)
    construction_transform=previous
    # Upright frame joins the vertical post directly, with no sloping support.
    var bottom: Vector3=root.position+root.basis*Vector3(0,-1.36,0)
    var stand_height: float=maxf(.20,bottom.y-FY)
    cylinder(.045,stand_height,Vector3(root.position.x,FY+stand_height*.5,root.position.z),metal)
    cylinder(.16,.035,Vector3(root.position.x,FY+.0175,root.position.z),metal)
func _portal_closure(direction: float) -> void:
    var end=ZA if direction<0.0 else ZB
    var z=end+direction*0.035;var top=5.37
    var concrete=_material(Color("#474b4d"),0.0,0.82)
    for track_x in [0.992,-11.732]:
        var x=float(track_x)
        # Straight framed opening; source finish and head-clock model retained.
        _solid(Vector3(3.88,top-TZ_PORTAL_TOP,.20),Vector3(x,(top+TZ_PORTAL_TOP)*.5,z+direction*.05),wall_stone)
        # Join lower walls and invert continuously to the arch without duplicate wall faces.
        for side in [-1.0,1.0]:
            var wall_x=x+side*1.94
            _solid(Vector3(.06,TZ_PORTAL_TOP+.55,10.02),Vector3(wall_x+side*.03,(TZ_PORTAL_TOP-.55)*.5,end+direction*4.99),concrete)
        box(Vector3(3.90,0.18,10.05),Vector3(x,-0.50,end+direction*5.0),concrete)
    # Close only solid architectural bays; keep the stair and single lift corridor open.
    _solid(Vector3(0.27,top+0.42,0.20),Vector3(CX+8.435,(top-0.42)*0.5,z+direction*0.05),concrete)
    _solid(Vector3(0.27,top+0.42,0.20),Vector3(CX-8.435,(top-0.42)*0.5,z+direction*0.05),concrete)
    if direction<0.0:
        _solid(Vector3(0.502,top+0.42,0.20),Vector3(CX-4.171,(top-0.42)*0.5,z-0.05),wall_stone)
        var beam_bottom=FY+float(layout.malinovka_head.corridor_clear_height_m)+0.15
        _solid(Vector3(1.32,top-beam_bottom,0.20),Vector3(CX+3.78,(top+beam_bottom)*0.5,z-0.05),cream)
    else:
        for side in [-1.0,1.0]:
            _solid(Vector3(0.902,top+0.42,0.20),Vector3(CX+side*3.971,(top-0.42)*0.5,z+0.05),wall_stone)

func _fascia_board(file: String,size: Vector2,p: Vector3,yaw: float) -> void:
    var basis=Basis(Vector3.UP,yaw)
    box(Vector3(size.x+0.07,size.y+0.06,0.055),p,metal,basis)
    picture(file,size,p+basis*Vector3(0,0,0.034),yaw)

func _glass_guard(a: Vector3,b: Vector3) -> void:
    _rounded_north_guard(a,b)
    var axis=(b-a).normalized()
    var lo=a+axis*0.075+Vector3.UP*0.12
    var hi=b-axis*0.075+Vector3.UP*0.89
    quad(lo,lo+Vector3.UP*0.77,hi,hi-Vector3.UP*0.77,parapet_glass,axis.cross(Vector3.UP))
    for t in [0.12,0.88]:
        var p=a.lerp(b,float(t))
        for h in [0.22,0.78]:sphere(Vector3(0.032,0.032,0.032),p+Vector3.UP*float(h),metal)
    var body=StaticBody3D.new();body.name="GlassParapetCollision"
    body.position=(a+b)*0.5+Vector3.UP*0.50
    body.rotation.y=atan2(-axis.z,axis.x)
    var shape=BoxShape3D.new();shape.size=Vector3(a.distance_to(b),1.0,0.04)
    var collision=CollisionShape3D.new();collision.shape=shape;body.add_child(collision);add_child(body)

func _end_parapets(direction: float) -> void:
    var north=direction<0.0
    var front=float(layout.malinovka_head.corridor_front_z_m) if north else float(layout.stairs[1].start_z_m)
    var side=1.0 if north else -1.0
    var return_z=front-direction*0.15
    var approach_z=front-direction*1.65
    var inner=4.42 if north else 3.56
    _glass_guard(Vector3(CX+side*4.90,FY,approach_z),Vector3(CX+side*4.90,FY,return_z))
    _glass_guard(Vector3(CX+side*4.90,FY,return_z),Vector3(CX+side*inner,FY,return_z))
    var opposite_inner=3.96 if north else 3.56
    _glass_guard(Vector3(CX-side*4.91,FY,return_z),Vector3(CX-side*opposite_inner,FY,return_z))

func _screens_and_access_points() -> void:
    var off_glass=_material(Color("#101416"),0.18,0.13)
    for item in layout.ceiling_devices:
        var direction=float(item.facing_axis_z)
        var z=float(item.z_m);var x=CX+2.10
        var basis=Basis(Vector3.UP,0.0 if direction>0.0 else PI)
        var centre=Vector3(x,5.93,z)
        box(Vector3(1.48,0.86,0.09),centre,black,basis)
        box(Vector3(1.37,0.75,0.012),centre+basis*Vector3(0,0,0.053),off_glass,basis)
        for dx in [-0.46,0.46]:rod(Vector3(x+float(dx),6.36,z),Vector3(x+float(dx),_vault_y(2.10)-0.02,z),0.016,black)
        # White ceiling device opposite the display: photographed housing/antennae;
        # its purpose is not asserted and no network behaviour is added.
        var px=CX-2.10;var py=_vault_y(-2.10)-0.09
        cylinder(0.16,0.06,Vector3(px,py,z),cream)
        for j in range(3):
            var a=float(j)*TAU/3.0
            cylinder(0.009,0.17,Vector3(px+cos(a)*0.09,py-0.11,z+sin(a)*0.09),white)


# TZ75.6: station-local geometry/equipment; no runtime source construction adapter.
const TZ_CONSIST_LENGTH := 80.72875107237697
const TZ_NOSE_LOCAL_Z := -10.055000305175781
const TZ_CLOCK_Y := 5.0
const TZ_HEADER_FRONT := 0.015
const TZ_PORTAL_HALF := 1.94
const TZ_PORTAL_TOP := 4.45
var _tz_boxes: Array[Dictionary]=[]

func _head_mirror_z(side: float) -> float:
    var front: float=float(layout.malinovka_head.corridor_front_z_m) if side>0.0 else float(layout.stairs[1].start_z_m)
    # The rail approaches 1.65m into the hall. Mirror is another .45m before it.
    return front+side*(1.65+.45)

func _tz_stop_z(side: float) -> float:
    return _head_mirror_z(side)+side*.50

func _tz_aim_mirror(root: Node3D,side: float) -> void:
    var direction: float=-side
    var stop: float=_tz_stop_z(side)
    var train_root: float=stop+direction*TZ_NOSE_LOCAL_Z
    var eye:=Vector3((0.992 if side>0.0 else -11.732)-side*.35,2.65,train_root+direction*8.6)
    # Keep the tall frame plumb. Aim across the boarding edge, not down at rail paint.
    var target:=Vector3(CX+side*4.25,eye.y,root.position.z+side*26.0)
    var to_eye: Vector3=eye-root.position
    var to_platform: Vector3=target-root.position
    to_eye.y=0.0;to_platform.y=0.0
    var normal: Vector3=(to_eye.normalized()+to_platform.normalized()).normalized()
    root.basis=Basis.looking_at(-normal,Vector3.UP)
    root.set_meta("active_cab_eye_m",eye)
    root.set_meta("platform_target_m",target)
    root.set_meta("stop_line_target_m",Vector3(.992 if side>0.0 else -11.732,-.158,stop))
    root.set_meta("wall_stop_target_m",Vector3(CX+side*TZ_STOP_WALL_X,1.41,stop))

func _tz_collision(label: String,size: Vector3,p: Vector3) -> void:
    var body:=StaticBody3D.new();body.name=label;body.position=p
    var shape:=BoxShape3D.new();shape.size=size
    var collider:=CollisionShape3D.new();collider.shape=shape;body.add_child(collider);add_child(body)
    body.set_meta("portable_collision",{"type":"box","size_m":size,"position_m":p})
    _tz_boxes.append({"id":label,"size_m":[size.x,size.y,size.z],"position_m":[p.x,p.y,p.z]})

func _tz_solid(label: String,size: Vector3,p: Vector3,mat: Material) -> void:
    box(size,p,mat)
    _tz_collision(label,size,p)

func _tz_clocks_and_stops() -> void:
    var infrastructure:=get_node("StationInfrastructure")
    for side in [1.0,-1.0]:
        var track: int=1 if side>0.0 else 2
        var direction: float=-side
        var x: float=.992 if side>0.0 else -11.732
        var portal: float=ZA if side>0.0 else ZB
        var clock:=infrastructure.get_node("Track1Portal1Clock" if side>0.0 else "Track2Portal2Clock") as Node3D
        clock.position=Vector3(x,TZ_CLOCK_Y,portal-direction*(TZ_HEADER_FRONT+.09))
        clock.rotation.y=0.0 if side>0.0 else PI
        clock.set_meta("mount","portal_lintel");clock.set_meta("head_only",true)
        for dx in [-.82,.82]:
            box(Vector3(.055,.085,.020),Vector3(x+float(dx),TZ_CLOCK_Y,portal-direction*(TZ_HEADER_FRONT+.0075)),metal)
        var stop: float=_tz_stop_z(side)
        var chalk:=_material(Color("#e9ebe5"),0.0,.76)
        var ink:=_material(Color("#202321"),0.0,.78)
        # Keep rail crowns unobstructed; paint bed spans clear of both rail feet.
        for span in [Vector2(-1.36,-.950),Vector2(-.670,.670),Vector2(.950,1.36)]:
            for i in range(10):
                var a: float=lerpf(span.x,span.y,float(i)/10.0)
                var b: float=lerpf(span.x,span.y,float(i+1)/10.0)
                box(Vector3(b-a,.025,.18),Vector3(x+(a+b)*.5,-.158,stop),chalk if i%2==0 else ink)
        for i in range(16):
            box(Vector3(.045,.12,.20),Vector3(CX+side*TZ_STOP_WALL_X,.45+(float(i)+.5)*.12,stop),chalk if i%2==0 else ink)
        var marker:=Marker3D.new();marker.name="Track%dNoseStop" % track
        marker.position=Vector3(x,0,stop);marker.rotation.y=PI if direction<0.0 else 0.0
        marker.set_meta("travel_direction_z",direction);marker.set_meta("train_length_m",TZ_CONSIST_LENGTH)
        marker.set_meta("train_root_stop_z",stop+direction*TZ_NOSE_LOCAL_Z)
        marker.set_meta("tail_z",stop-direction*TZ_CONSIST_LENGTH)
        get_node("Connections").add_child(marker)
        var old:=get_node("PassengerAnchors").get_node_or_null("V106StopTrack"+str(track)) as Node3D
        if old!=null:
            old.position=Vector3(x,0,stop+direction*TZ_NOSE_LOCAL_Z)
            old.rotation.y=marker.rotation.y
            old.set_meta("nose_stop_z",stop);old.set_meta("train_root_stop_z",old.position.z)

func _tz_foundation(finish: Material) -> void:
    var height: float=FY-.20+.55
    _tz_solid("PlatformFoundation",Vector3(10,height,ZB-ZA),Vector3(CX,(FY-.20-.55)*.5,MID),finish)
    var source:=load(TZ_TRACK_SCRIPT).new() as Node3D
    var ballast: Material=source.call("_grain",Color("#383b38"),false)
    source.free()
    for x in [.992,-11.732]:
        _tz_collision("TrackBedFoundation",Vector3(3.18,.22,ZB-ZA),Vector3(float(x),-.44,MID))
    for side in [-1.0,1.0]:
        _tz_solid("TrackOuterShoulder",Vector3(.483,.22,ZB-ZA),Vector3(CX+side*8.1935,-.44,MID),ballast)
        _tz_solid("TrackWallFoot",Vector3(.25,.55,ZB-ZA),Vector3(CX+side*8.56,-.275,MID),finish)

func _tz_roof_strip(a: Vector3,b: Vector3,c: Vector3,d: Vector3,mat: Material,offset: Vector3=Vector3(0,.16,0),hint: Vector3=Vector3.DOWN) -> void:
    # Same original interior profile, with a 160 mm back and closed perimeter.
    var up: Vector3=offset
    var faces: Array=[ [a,b,c,d], [a+up,d+up,c+up,b+up],
        [a,b,b+up,a+up], [b,c,c+up,b+up],
        [c,d,d+up,c+up], [d,a,a+up,d+up] ]
    var shape:=ConcavePolygonShape3D.new()
    var triangles:=PackedVector3Array()
    for face_index in range(faces.size()):
        var face: Array=faces[face_index]
        quad(face[0],face[1],face[2],face[3],mat,hint if face_index==0 else -hint if face_index==1 else Vector3.ZERO)
        for index in [0,2,1,0,3,2]: triangles.append(face[index])
    shape.set_faces(triangles);shape.backface_collision=true
    var body:=StaticBody3D.new();body.name="RoofProfileCollision"
    var collider:=CollisionShape3D.new();collider.shape=shape;body.add_child(collider);add_child(body)
    body.set_meta("portable_collision",{"type":"static_trimesh","faces_m":triangles})

const TZ_TRACK_SCRIPT := "res://modules/stations/petrovshchina/track_detail.gd"
const TZ_STOP_WALL_X := 8.23

func _tz_integrity() -> void:
    _tz_foundation(dark_stone)
    for data in layout.stairs:
        var centre: float=CX+float(data.get("centre_offset_x_m",0.0))
        var start: float=float(data.start_z_m)
        var direction: float=float(data.direction)
        var width: float=float(layout.stair_width_m)
        var run: float=float(layout.stair_run_m)
        var rise: float=float(layout.stair_rise_m)
        var landing: float=float(layout.stair_landing_m)
        var finish: float=start+direction*(29.5*run+landing)
        # Existing treads are already solid riser-to-base boxes with collisions.
        # Fill ONLY below the two thin landings; neither the stair path nor lift
        # corridor is closed, and no panel is placed across a running track.
        var middle: float=start+direction*(14.5*run+landing*.5)
        var underside: float=FY+15.0*rise-.20
        _tz_solid("MidLandingFoundation",Vector3(width,underside-FY,landing),Vector3(centre,(underside+FY)*.5,middle),stair_stone)
        underside=FY+30.0*rise-.20
        _tz_solid("UpperLandingFoundation",Vector3(width,underside-FY,4.0),Vector3(centre,(underside+FY)*.5,finish+direction*2.0),stair_stone)
        var far: float=finish+direction*4.0
        var edge: float=ZA if direction<0.0 else ZB
        _tz_solid("ExternalStairFoundation",Vector3(width+.64,FY+.55,absf(far-edge)),Vector3(centre,(FY-.55)*.5,(edge+far)*.5),stair_stone)
        # Return the two open ends of the upper roof to the existing cheek tops.
        var roof: float=FY+30.0*rise+2.56
        # Existing side walls already extend above the original roof.
        # Complete just its last 1.18 m and the final side-wall returns.
        _tz_solid("StairRoofEnd",Vector3(width,.18,1.18),Vector3(centre,roof+.09,start+direction*13.59),cream)
        for side in [-1.0,1.0]:
            _tz_solid("StairWallEnd",Vector3(.32,roof-FY,.55),Vector3(centre+side*(width*.5+.16),(roof+FY)*.5,start+direction*13.825),wall_stone)
        # This band is above pedestrian clearance, leaving the intended exit open.
        _tz_solid("StairExitHead",Vector3(width,.30,.16),Vector3(centre,roof-.15,far),cream)

    for direction in [-1.0,1.0]:
        var end: float=ZA if direction<0.0 else ZB
        for i in range(48):
            var x0: float=-8.6+float(i)*17.2/48.0
            var x1: float=-8.6+float(i+1)*17.2/48.0
            _tz_roof_strip(Vector3(CX+x0,5.505,end),Vector3(CX+x1,5.505,end),Vector3(CX+x1,_vault_y(x1),end),Vector3(CX+x0,_vault_y(x0),end),end_gloss if direction<0.0 else end_ivory,Vector3(0,0,direction*.16),Vector3(0,0,-direction))

    var corridor: Dictionary=layout.malinovka_head
    var back: float=float(corridor.corridor_back_z_m)-.06
    var front: float=minf(ZA,float(corridor.corridor_front_z_m)+.06)
    _tz_solid("LiftCorridorFoundation",Vector3(1.30,FY-.20+.55,front-back),Vector3(CX+float(corridor.corridor_centre_offset_x_m)+.01,(FY-.20-.55)*.5,(front+back)*.5),stair_stone)
