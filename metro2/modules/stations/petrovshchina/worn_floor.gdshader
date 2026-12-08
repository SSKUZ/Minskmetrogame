shader_type spatial;
uniform sampler2D stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_p;
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
float hash2(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise2(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.0-2.0*f);return mix(mix(hash2(i),hash2(i+vec2(1,0)),f.x),mix(hash2(i+vec2(0,1)),hash2(i+vec2(1,1)),f.x),f.y);}
void fragment(){
    vec2 q=world_p.xz;
    vec3 grain=texture(stone,q/.60).rgb;
    float patch=noise2(q*.48)*.55+noise2(q*2.7)*.30+noise2(q*11.0)*.15;
    float speck=step(.94,hash2(floor(q*230.0)));
    float detail=1.0-smoothstep(.002,.012,max(fwidth(q.x),fwidth(q.y)));
    float used=.84+.19*patch;
    ALBEDO=grain*vec3(1.015,1.0,.965)*used*(1.0-.65*speck*detail);
    ROUGHNESS=.29+.13*(1.0-patch);SPECULAR=.62;
}
