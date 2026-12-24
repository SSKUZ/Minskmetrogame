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
uniform float relief_metres = 0.00035;
uniform bool mineral_cladding = false;
uniform sampler2D stone_map : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform float panel_width_m = 0.60;
uniform float panel_height_m = 1.20;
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
    float height=(grain-0.5)*relief_metres;
    float variation=(grain-0.5)*0.035+(broad-0.5)*0.018;
    ALBEDO=base_colour.rgb*(1.0+variation);
    ROUGHNESS=clamp(roughness_level+(grain-0.5)*0.12,0.25,0.85);
    if (mineral_cladding) {
        vec2 tile_size=vec2(panel_width_m,panel_height_m);
        vec2 tile=floor(uv/tile_size);
        vec2 within=mod(uv,tile_size);
        vec2 edge=min(within,tile_size-within);
        float aa=max(fwidth(uv.x),fwidth(uv.y));
        float seam=1.0-smoothstep(0.0015,0.0015+aa,min(edge.x,edge.y));
        vec3 photograph=texture(stone_map,uv/0.75).rgb;
        float mineral=grain_noise(uv/0.013);
        float vein=grain_noise(uv*vec2(1.9,8.0)+vec2(broad*2.0,0.0));
        float tile_tone=(grain_hash(tile)-0.5)*0.045;
        vec3 stone_colour=base_colour.rgb*(0.82+0.36*photograph);
        stone_colour*=1.0+tile_tone+(mineral-0.5)*0.17+(vein-0.5)*0.085;
        ALBEDO=stone_colour*(1.0-seam*0.25);
        ROUGHNESS=clamp(roughness_level+(mineral-0.5)*0.18+seam*0.17,0.3,0.78);
        height+=(mineral-0.5)*0.00055-seam*0.0009;
    }
    METALLIC=metalness;
    SPECULAR=specular_level;
    vec3 dx=dFdx(VERTEX);
    vec3 dy=dFdy(VERTEX);
    vec3 rx=cross(dy,NORMAL);
    vec3 ry=cross(NORMAL,dx);
    float determinant=dot(dx,rx);
    vec3 gradient=(rx*dFdx(height)+ry*dFdy(height))*sign(determinant)/max(abs(determinant),0.000001);
    NORMAL=normalize(NORMAL-gradient);
    EMISSION=fill_colour.rgb*fill_energy;
}
