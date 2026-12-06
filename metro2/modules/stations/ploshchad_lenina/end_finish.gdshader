shader_type spatial;
render_mode cull_disabled;
uniform sampler2D stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 tint : source_color = vec3(.92,.91,.86);
uniform float dirt_strength = .12;
uniform bool panel_joints = true;
varying vec3 p;
varying vec3 n;
void vertex(){p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;n=abs(MODEL_NORMAL_MATRIX*NORMAL);}
float hash(vec3 q){return fract(sin(dot(q,vec3(127.1,311.7,74.7)))*43758.5453);}
float noise(vec3 q){
 vec3 i=floor(q),f=fract(q);f=f*f*(3.0-2.0*f);
 return mix(mix(mix(hash(i),hash(i+vec3(1,0,0)),f.x),mix(hash(i+vec3(0,1,0)),hash(i+vec3(1,1,0)),f.x),f.y),mix(mix(hash(i+vec3(0,0,1)),hash(i+vec3(1,0,1)),f.x),mix(hash(i+vec3(0,1,1)),hash(i+vec3(1,1,1)),f.x),f.y),f.z);
}
void fragment(){
 vec3 w=pow(n,vec3(6.0));w/=max(dot(w,vec3(1.0)),.001);
 vec3 c=texture(stone,p.zy/vec2(1.1,.58)).rgb*w.x+texture(stone,p.xz/1.1).rgb*w.y+texture(stone,p.xy/vec2(1.1,.58)).rgb*w.z;
 float patina=noise(p*vec3(.76,.55,.72))*.65+noise(p*vec3(2.4,.62,2.4))*.35;
 float streak=pow(noise(p*vec3(4.0,.16,4.0)),3.0);
 float seam=0.0;
 if(panel_joints){float d=abs(fract(p.y/.58+.5)-.5)*.58;float aa=max(fwidth(p.y),.0005);seam=1.0-smoothstep(.001,.003+aa,d);}
 ALBEDO=clamp(c*tint*(1.0-dirt_strength*(patina+.35*streak))-vec3(seam*.038),vec3(.0),vec3(1.0));
 ROUGHNESS=.72+patina*.12;SPECULAR=.26;
}
