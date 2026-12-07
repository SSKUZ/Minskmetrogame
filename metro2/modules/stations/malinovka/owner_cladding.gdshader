shader_type spatial;
uniform float axis_x=0.0;
uniform float pitch_m=.16;
uniform vec4 milk : source_color=vec4(.941,.886,.788,1.0);
varying vec3 world_p;
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
void fragment(){
    float coord=mix(world_p.z,world_p.x+5.37,axis_x);
    float phase=fract(coord/pitch_m);
    float distance_m=min(phase,1.0-phase)*pitch_m;
    float aa=max(fwidth(coord),.0004);
    float joint=1.0-smoothstep(.0012,.003+aa,distance_m);
    float patina=.5+.5*sin(world_p.z*.71+sin(world_p.x*2.7));
    ALBEDO=milk.rgb*(1.0-.018*patina)*(1.0-.10*joint);
    EMISSION=milk.rgb*.16;
    ROUGHNESS=.27+.035*patina+.04*joint;METALLIC=.04;SPECULAR=.58;
}
