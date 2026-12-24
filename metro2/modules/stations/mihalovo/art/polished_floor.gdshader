shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Native mesh geometry and a repeatable stone map remain independently exportable.
uniform sampler2D grain_map : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec4 stone_tint : source_color = vec4(1.0);
uniform float slab_variation = 0.0;
uniform float cloud_strength = 0.0;
uniform bool north_reflections = false;
uniform float specular_level = 0.80;
uniform float reflection_strength = 1.0;
uniform float stone_roughness = 0.13;
// Opt-in only for platform finishes. Stair/track-wall materials keep their
// existing parameters and appearance; all detail remains normal/roughness data.
uniform float micro_strength = 0.0; // height in metres
uniform float mineral_contrast = 0.0;
uniform float joint_width_m = 0.0;
uniform float floor_y = 1.1805;
uniform mat4 module_inverse;
uniform int lamp_count = 0;
uniform vec4 lamp_a[12]; // xyz endpoint, w luminous width in metres
uniform vec4 lamp_b[12]; // xyz endpoint, w tube pitch in metres
uniform vec4 lamp_pattern[12]; // phase offset and actual half-gap of the fluorescent lens
varying vec3 station_position;
varying vec3 station_normal;

void vertex() {
    station_position = (module_inverse * MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
    station_normal = normalize(mat3(module_inverse) * MODEL_NORMAL_MATRIX * NORMAL);
}

float stone_hash(vec2 p) {
    return fract(sin(dot(p, vec2(127.1,311.7))) * 43758.5453);
}
float stone_cloud(vec2 p) {
    vec2 i = floor(p); vec2 f = fract(p); f = f*f*(3.0-2.0*f);
    return mix(mix(stone_hash(i),stone_hash(i+vec2(1.0,0.0)),f.x),
        mix(stone_hash(i+vec2(0.0,1.0)),stone_hash(i+vec2(1.0)),f.x),f.y);
}
void fragment() {
    vec3 n = abs(normalize(station_normal));
    vec2 uv = n.y > max(n.x, n.z) ? station_position.xz :
        (n.x > n.z ? station_position.zy : station_position.xy);
    vec3 stone = texture(grain_map, uv / 0.6).rgb;
    float slab = (stone_hash(floor(uv / 0.6)) - 0.5) * slab_variation;
    float cloud = (stone_cloud(uv * 2.7) - 0.5) * cloud_strength;
    stone = clamp(stone * stone_tint.rgb + vec3(slab + cloud), vec3(0.0), vec3(1.0));
    ALBEDO = stone;
    ROUGHNESS = stone_roughness;
    SPECULAR = specular_level;
    METALLIC = 0.0;
    if (micro_strength > 0.0) {
        float grain_height = dot(texture(grain_map, uv / 0.6).rgb, vec3(0.2126,0.7152,0.0722));
        vec2 edge = min(mod(uv,vec2(0.6)),vec2(0.6)-mod(uv,vec2(0.6)));
        float seam = 0.0;
        if (joint_width_m > 0.0) {
            float aa = max(fwidth(uv.x),fwidth(uv.y));
            seam = 1.0-smoothstep(joint_width_m,joint_width_m+aa,min(edge.x,edge.y));
        }
        float mineral = stone_cloud(uv/0.009);
        float crystal = stone_cloud(uv/0.022+vec2(0.37,0.91));
        float veins = stone_cloud(uv*vec2(2.2,5.5));
        float texture_luma = dot(stone,vec3(0.2126,0.7152,0.0722));
        vec3 colour_detail = (stone-vec3(texture_luma))*0.2;
        ALBEDO = clamp(stone+colour_detail+vec3((mineral-0.5)*mineral_contrast+
            (crystal-0.5)*mineral_contrast*0.6+(veins-0.5)*0.035),vec3(0.015),vec3(0.98));
        ALBEDO *= 1.0-seam*0.23;
        ROUGHNESS = clamp(stone_roughness+(grain_height-0.5)*0.12+
            (mineral-0.5)*0.12+seam*0.18,0.29,0.75);
        float height = (grain_height*0.55+mineral*0.3+crystal*0.15)*micro_strength-seam*micro_strength*1.5;
        vec3 dx = dFdx(VERTEX);
        vec3 dy = dFdy(VERTEX);
        vec3 rx = cross(dy,NORMAL);
        vec3 ry = cross(NORMAL,dx);
        float determinant = dot(dx,rx);
        vec3 gradient = (rx*dFdx(height)+ry*dFdy(height))*sign(determinant)/max(abs(determinant),0.000001);
        NORMAL = normalize(NORMAL-gradient);
    }
    EMISSION = vec3(0.0);
    // Floor polish: virtual light intersection with the reflected viewing ray.
    // Fixture-only approximation; no full-scene reflection or hidden-light occlusion.
    vec3 eye = (module_inverse * vec4(CAMERA_POSITION_WORLD, 1.0)).xyz;
    float eye_height = eye.y - station_position.y;
    if (station_normal.y > 0.9 && abs(station_position.y - floor_y) < 0.12 && eye_height > 0.05) {
        float shine = 0.0;
        for (int i = 0; i < 12; i++) {
            if (i >= lamp_count) { break; }
            vec3 a = lamp_a[i].xyz;
            vec3 b = lamp_b[i].xyz;
            float height = a.y - station_position.y;
            vec2 hit = station_position.xz + (station_position.xz - eye.xz) * height / eye_height;
            vec2 ab = b.xz - a.xz;
            float segment_length = length(ab);
            float u = clamp(dot(hit - a.xz, ab) / max(dot(ab, ab), 0.0001), 0.0, 1.0);
            float distance_to_light = length(hit - (a.xz + ab * u));
            float half_width = lamp_a[i].w * 0.5;
            float softness = 0.035 + stone_roughness * 0.10 + fwidth(distance_to_light);
            float glow = 1.0 - smoothstep(half_width, half_width + softness, distance_to_light);
            float along = u * segment_length + (north_reflections ? lamp_pattern[i].x : 0.0);
            float pitch = max(lamp_b[i].w, 0.2);
            float tube_edge = min(mod(along, pitch), pitch - mod(along, pitch));
            float coupler = north_reflections ? smoothstep(lamp_pattern[i].y - 0.01, lamp_pattern[i].y + 0.02, tube_edge) : smoothstep(0.04, 0.12, tube_edge);
            shine = max(shine, glow * coupler);
        }
        float grazing = 1.0 - clamp(eye_height / max(length(eye - station_position), 0.01), 0.0, 1.0);
        float fresnel = 0.17 + 0.65 * pow(grazing, 5.0);
        float grain = clamp(dot(stone, vec3(0.3333)) * 0.25 + 0.84, 0.84, 1.0);
        EMISSION = vec3(1.0, 0.97, 0.88) * shine * fresnel * grain * reflection_strength;
    }
}
