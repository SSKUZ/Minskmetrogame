shader_type spatial;
render_mode cull_disabled;
uniform vec4 paint_color : source_color = vec4(.894,.890,.867,1.0);
uniform float age_amount = .055;
varying vec3 p;
void vertex(){p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;}
float h(vec3 q){return fract(sin(dot(q,vec3(127.1,311.7,74.7)))*43758.5453);}
float noise(vec3 q){vec3 i=floor(q),f=fract(q);f=f*f*(3.0-2.0*f);return mix(mix(mix(h(i),h(i+vec3(1,0,0)),f.x),mix(h(i+vec3(0,1,0)),h(i+vec3(1,1,0)),f.x),f.y),mix(mix(h(i+vec3(0,0,1)),h(i+vec3(1,0,1)),f.x),mix(h(i+vec3(0,1,1)),h(i+vec3(1,1,1)),f.x),f.y),f.z);}
void fragment(){
 float footprint=max(length(dFdx(p)),length(dFdy(p)));
 float grain=(h(floor(p*95.0))-.5)*(1.0-smoothstep(.35,1.2,footprint*95.0));
 float mottling=(noise(p*.7)-.5)*.032+(noise(p*2.7)-.5)*.010;
 float stains=noise(p*vec3(.8,.65,.52))*.65+noise(p*vec3(3.0,.22,2.5))*.35;
 ALBEDO=paint_color.rgb*(1.0-age_amount*stains)+vec3(mottling+grain*.007);
 ROUGHNESS=.89;SPECULAR=.22;
}
