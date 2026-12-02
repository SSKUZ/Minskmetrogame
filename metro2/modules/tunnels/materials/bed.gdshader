shader_type spatial;
render_mode ambient_light_disabled, diffuse_burley;
varying vec3 p;
void vertex() { p=VERTEX; }
float h(vec2 v) { return fract(sin(dot(v,vec2(127.1,311.7)))*43758.5453); }
void fragment() {
    float grains = h(floor(p.xz*105.0));
    float patches = h(floor(p.xz*vec2(4.0,1.0)));
    float center = 1.0-smoothstep(.25,1.1,abs(p.x));
    float c = .16+(grains-.5)*.045+(patches-.5)*.035-center*.025;
    ALBEDO=vec3(c*1.02,c,c*.93);
    ROUGHNESS=.96-center*.12;
}
