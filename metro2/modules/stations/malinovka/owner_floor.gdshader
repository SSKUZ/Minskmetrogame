shader_type spatial;
uniform sampler2D stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_p;
float hash2(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise2(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.0-2.0*f);return mix(mix(hash2(i),hash2(i+vec2(1,0)),f.x),mix(hash2(i+vec2(0,1)),hash2(i+vec2(1,1)),f.x),f.y);}
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
void fragment(){
    vec2 q=world_p.xz;
    vec3 grain=texture(stone,q/.60).rgb;
    float l=dot(grain,vec3(.2126,.7152,.0722));
    float wear=noise2(q*1.4)*.50+noise2(q*7.0)*.30+noise2(q*29.0)*.20;
    vec3 grey=mix(grain,vec3(l)*vec3(1.015,1.0,.95),.65);
    ALBEDO=grey*(.82+.14*wear)+vec3(.015,.014,.010);
    ROUGHNESS=.25+.11*wear;SPECULAR=.65;
}
