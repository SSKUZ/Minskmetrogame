shader_type spatial;
uniform float tile_m=.40;
uniform vec4 glaze : source_color=vec4(.89,.865,.79,1.0);
varying vec3 world_p;
varying vec3 world_n;
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;world_n=normalize(MODEL_NORMAL_MATRIX*NORMAL);}
void fragment(){
    vec2 q=vec2(dot(world_p.xz,abs(world_n.zx)),world_p.y);
    vec2 phase=fract(q/tile_m);
    vec2 edge=min(phase,1.0-phase)*tile_m;
    float aa=max(max(fwidth(q.x),fwidth(q.y))*.5,.0003);
    float joint=(1.0-smoothstep(max(0.0,.0018-aa),.0018+aa,min(edge.x,edge.y)))*min(1.0,.0018/aa);
    ALBEDO=glaze.rgb;
    ALBEDO=mix(ALBEDO,ALBEDO*.56,joint);
    ROUGHNESS=.28+.25*joint;SPECULAR=.5;
}
