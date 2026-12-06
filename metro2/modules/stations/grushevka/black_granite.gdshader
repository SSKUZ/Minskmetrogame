shader_type spatial;
uniform sampler2D stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 p;varying vec3 n;
void vertex(){p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;n=abs(MODEL_NORMAL_MATRIX*NORMAL);}
void fragment(){
 vec3 w=pow(n,vec3(6.0));w/=max(dot(w,vec3(1.0)),.001);
 vec3 c=texture(stone,p.zy/vec2(.95,.50)).rgb*w.x+texture(stone,p.xz/.95).rgb*w.y+texture(stone,p.xy/vec2(.95,.50)).rgb*w.z;
 float l=dot(c,vec3(.2126,.7152,.0722));
 float chips=pow(l,5.0)*.20;
 ALBEDO=vec3(.030+l*.20+chips)*vec3(1.02,1.0,.98);
 ROUGHNESS=.34;SPECULAR=.48;
}
