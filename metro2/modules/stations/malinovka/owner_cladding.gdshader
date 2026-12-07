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
    float width=.0045;
    float joint=(1.0-smoothstep(max(0.0,width-aa),width+aa,distance_m))
        *min(1.0,width/aa)*(1.0-smoothstep(pitch_m*.08,pitch_m*.3,aa));
    ALBEDO=mix(milk.rgb,vec3(.025,.028,.024),joint*.96);
    EMISSION=milk.rgb*.13*(1.0-joint);
    ROUGHNESS=.19+.45*joint;METALLIC=.04;SPECULAR=.5;
}
