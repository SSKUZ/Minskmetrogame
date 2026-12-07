shader_type spatial;
uniform float centre_x=-5.37;
uniform float half_width=2.15;
varying vec3 world_p;
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
void fragment(){
    float rim=pow(clamp(abs(world_p.x-centre_x)/half_width,0.0,1.0),4.0);
    float spectrum=0.5+0.5*sin(world_p.z*0.16);
    vec3 white=mix(vec3(0.96,0.98,1.0),vec3(1.0,0.98,0.92),spectrum);
    ALBEDO=vec3(0.82,0.84,0.81);
    ROUGHNESS=0.72;
    EMISSION=white*(0.015+rim*0.13);
}
