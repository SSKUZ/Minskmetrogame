shader_type spatial;
uniform float origin_z=0.0;
uniform float direction_z=1.0;
varying float distance_m;
void vertex(){distance_m=((MODEL_MATRIX*vec4(VERTEX,1.0)).z-origin_z)*direction_z;}
void fragment(){
    float fade=smoothstep(7.7,14.2,distance_m);
    ALBEDO=mix(vec3(.77,.70,.58),vec3(.001),fade);
    EMISSION=vec3(.055,.048,.036)*(1.0-fade);
    ROUGHNESS=.65;
}
