shader_type spatial;
render_mode cull_disabled;
uniform sampler2D artwork : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D letter_relief : filter_linear_mipmap;
uniform vec2 crop = vec2(0.0, 1.0);
uniform bool central = false;
uniform bool plain_panel = false;
uniform bool flip_pattern = false;
uniform vec4 enamel : source_color = vec4(0.898, 0.875, 0.776, 1.0);
varying vec3 wall_position;

void vertex() {
    wall_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
    // One subtle enamel grain at the same physical scale on BOTH wall types.
    // No photographic background, baked panel seams or exposure gradients.
    vec2 cell = floor(wall_position.zy * 900.0);
    float grain = fract(sin(dot(cell, vec2(12.9898, 78.233))) * 43758.5453);
    vec3 finish = enamel.rgb * (0.997 + grain * 0.006);
    ALBEDO = finish;
    if (!plain_panel) {
        vec2 sample_uv = UV;
        if (!central) {
            sample_uv.x = mix(crop.x, crop.y, flip_pattern ? 1.0 - UV.x : UV.x);
            sample_uv.y = UV.y * 0.963;
        }
        vec3 photo = texture(artwork, sample_uv).rgb;
        // Classify photographic pigment in display colour space; source_color
        // has already decoded the sampled photograph into linear light.
        vec3 pigment_rgb = pow(max(photo, vec3(0.0)), vec3(1.0 / 2.2));
        float green_ink = smoothstep(1.08, 1.27,
            (pigment_rgb.g + 0.003) / (pigment_rgb.r + 0.003));
        float berry_ink = smoothstep(1.20, 1.48,
            (pigment_rgb.r + 0.003) / (pigment_rgb.g + 0.003))
            * (1.0 - smoothstep(0.42, 0.60, pigment_rgb.r));
        float pigment = max(green_ink, berry_ink);
        if (central) {
            float letter_zone = step(0.267, UV.x) * step(UV.x, 0.885)
                * step(0.36, UV.y) * step(UV.y, 0.855);
            float relief = smoothstep(0.02, 0.18, texture(letter_relief, UV).r);
            pigment = max(pigment, relief * letter_zone);
            // The source photograph includes a sliver of green at its foot.
            // Only the separate continuous mesh supplies the station's band.
            pigment *= 1.0 - step(0.963, UV.y);
        }
        ALBEDO = mix(finish, photo, clamp(pigment, 0.0, 1.0));
    }
    ROUGHNESS = 0.46;
    METALLIC = 0.0;
}
