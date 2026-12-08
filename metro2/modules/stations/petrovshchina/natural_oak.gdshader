shader_type spatial;
uniform sampler2D wood : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_p;
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
float h(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.0-2.0*f);return mix(mix(h(i),h(i+vec2(1,0)),f.x),mix(h(i+vec2(0,1)),h(i+vec2(1,1)),f.x),f.y);}
void fragment(){
    vec2 q=vec2(world_p.x+5.37,world_p.z);
    float section=floor(q.y/.54);
    float bend=n(vec2(q.x*1.6,section*.71));
    vec2 uv=vec2(q.x/.90,q.y/.54+bend*.23);
    vec3 grain=texture(wood,uv).rgb;
    float fibre=n(vec2(q.x*3.0,q.y*110.0+bend*13.0));
    float figuring=n(vec2(q.x*2.0,q.y*13.0));
    ALBEDO=grain*vec3(1.025,.99,.94)*(.89+.13*figuring+.10*fibre)*(.94+.09*h(vec2(section,0)));
    ROUGHNESS=.35+.06*(1.0-fibre);SPECULAR=.42;
}
