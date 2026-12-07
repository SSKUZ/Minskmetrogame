shader_type spatial;
uniform bool wood=false;
uniform sampler2D grain_map : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_p;
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
void fragment(){
    vec2 q=wood?world_p.xz/vec2(.90,.54):vec2(world_p.x+world_p.z*.35,world_p.y);
    vec3 source=texture(grain_map,q).rgb;
    float l=dot(source,vec3(.2126,.7152,.0722));
    float wave=sin(q.x*8.0+sin(q.y*4.8)*1.8+l*5.0);
    float vein=pow(1.0-abs(wave),18.0);
    if(wood){
        ALBEDO=vec3(.38,.225,.105)*(.73+.55*l)+vec3(.045,.026,.008)*wave;
        ROUGHNESS=.28+.05*(1.0-l);SPECULAR=.56;
    }else{
        ALBEDO=vec3(.72,.665,.56)*(.92+.12*l)-vec3(.065,.055,.04)*vein;
        ROUGHNESS=.34;SPECULAR=.48;
    }
    EMISSION=ALBEDO*.075;
}
