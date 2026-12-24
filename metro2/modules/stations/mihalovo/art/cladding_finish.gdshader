shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Metre-based, non-destructive finish. Meshes, colours, seams and original
// texture resources remain available to the station's portable source snapshot.
uniform vec4 base_colour : source_color = vec4(1.0);
uniform vec4 fill_colour : source_color = vec4(0.0);
uniform float fill_energy = 0.0;
uniform float roughness_level = 0.48;
uniform float metalness = 0.0;
uniform float specular_level = 0.4;
uniform float grain_metres = 0.006;
uniform float relief_metres = 0.00007;
varying vec3 surface_position;
varying vec3 surface_normal;

void vertex() {
    surface_position=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;
    surface_normal=normalize(MODEL_NORMAL_MATRIX*NORMAL);
}
float grain_hash(vec2 p) {
    return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);
}
float grain_noise(vec2 p) {
    vec2 i=floor(p);
    vec2 f=fract(p);
    f=f*f*(3.0-2.0*f);
    return mix(mix(grain_hash(i),grain_hash(i+vec2(1.0,0.0)),f.x),
        mix(grain_hash(i+vec2(0.0,1.0)),grain_hash(i+vec2(1.0)),f.x),f.y);
}
void fragment() {
    vec3 n=abs(normalize(surface_normal));
    vec2 uv=surface_position.xy;
    if (n.y>max(n.x,n.z)) {
        uv=surface_position.xz;
    } else if (n.x>n.z) {
        uv=surface_position.zy;
    }
    float grain=grain_noise(uv/grain_metres);
    float broad=grain_noise(uv*1.7);
    ALBEDO=base_colour.rgb*(0.991+grain*0.012+broad*0.006);
    METALLIC=metalness;
    SPECULAR=specular_level;
    ROUGHNESS=clamp(roughness_level+(grain-0.5)*0.065,0.25,0.85);
    float height=(grain-0.5)*relief_metres;
    vec3 dx=dFdx(VERTEX);
    vec3 dy=dFdy(VERTEX);
    vec3 rx=cross(dy,NORMAL);
    vec3 ry=cross(NORMAL,dx);
    float determinant=dot(dx,rx);
    vec3 gradient=(rx*dFdx(height)+ry*dFdy(height))*sign(determinant)/max(abs(determinant),0.000001);
    NORMAL=normalize(NORMAL-gradient);
    EMISSION=fill_colour.rgb*fill_energy;
}
