shader_type spatial;
render_mode cull_disabled;
uniform sampler2D paint : source_color,filter_linear_mipmap_anisotropic,repeat_enable;
varying vec3 p;
varying vec3 n;
void vertex(){p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;n=abs(MODEL_NORMAL_MATRIX*NORMAL);}
float h(vec3 q){return fract(sin(dot(q,vec3(127.1,311.7,74.7)))*43758.5453);}
float noise(vec3 q){
vec3 i=floor(q),f=fract(q);f=f*f*(3.0-2.0*f);
return mix(mix(mix(h(i),h(i+vec3(1,0,0)),f.x),mix(h(i+vec3(0,1,0)),h(i+vec3(1,1,0)),f.x),f.y),mix(mix(h(i+vec3(0,0,1)),h(i+vec3(1,0,1)),f.x),mix(h(i+vec3(0,1,1)),h(i+vec3(1,1,1)),f.x),f.y),f.z);
}
void fragment(){
vec3 weights=pow(n,vec3(6.0));weights/=max(dot(weights,vec3(1.0)),0.001);
vec3 paint_color=texture(paint,p.zy/1.4).rgb*weights.x+texture(paint,p.xz/1.4).rgb*weights.y+texture(paint,p.xy/1.4).rgb*weights.z;
float footprint=max(length(dFdx(p)),length(dFdy(p)));
float sand=(h(floor(p*95.0))-0.5)*(1.0-smoothstep(.35,1.2,footprint*95.0));
float fine=(h(floor(p*210.0))-0.5)*(1.0-smoothstep(.35,1.2,footprint*210.0));
float stains=noise(p*vec3(.62,.85,.39))*.6+noise(p*2.7)*.4;
float spring_dirt=smoothstep(6.7,8.9,abs(p.x+5.37));
float course=1.0-smoothstep(.008,.025,abs(sin((p.z+4.976)*3.14159265/(89.176/26.0))));
ALBEDO=clamp(paint_color*mix(vec3(.82,.81,.76),vec3(.99,.985,.97),stains)-vec3(spring_dirt*.024+course*.018)+vec3(sand*.014+fine*.006),vec3(0.0),vec3(1.0));
ROUGHNESS=clamp(0.88+sand*0.08,0.0,1.0);SPECULAR=0.23;
NORMAL_MAP=vec3(0.5+sand*0.045,0.5+fine*0.035,1.0);NORMAL_MAP_DEPTH=0.18;
}
