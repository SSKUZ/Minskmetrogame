shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D surface_texture : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec3 entrance_world;
uniform vec3 axis_world;
uniform float depth_m = 14.0;
uniform vec3 tint : source_color = vec3(1.0);
varying vec3 world_point;
varying vec3 world_normal;
void vertex(){world_point=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;world_normal=abs(MODEL_NORMAL_MATRIX*NORMAL);}
void fragment(){
 float d=max(0.0,dot(world_point-entrance_world,axis_world));
 float light=0.76*pow(1.0-smoothstep(0.5,depth_m,d),1.8);
 vec2 uv=world_point.xy;
 if(world_normal.y>0.5)uv=world_point.xz;else if(world_normal.x>0.5)uv=world_point.zy;
 ALBEDO=texture(surface_texture,uv).rgb*tint*light;
}
