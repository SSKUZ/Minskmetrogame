shader_type spatial;
render_mode cull_disabled;
uniform sampler2D artwork : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D letter_relief : filter_linear_mipmap;
uniform vec2 crop = vec2(0.0, 1.0);
uniform bool central = false;
uniform bool plain_panel = false;
uniform bool flip_pattern = false;
uniform vec4 enamel : source_color = vec4(.941, .886, .788, 1.0);

void fragment() {
    // The full-length backing is the ONLY milk background. Art meshes have
    // cut-out backgrounds, so their rectangular bounds can never form panels.
    ALBEDO = enamel.rgb;
    if (!plain_panel) {
        vec2 sample_uv = UV;
        if (!central) {
            sample_uv.x = mix(crop.x, crop.y, flip_pattern ? 1.0 - UV.x : UV.x);
            sample_uv.y = UV.y * 0.963;
        }
        vec3 photo = texture(artwork, sample_uv).rgb;
        // Compare with clean enamel sampled through the SAME texture/sampler.
        // No guessed gamma transform: ratios work in the active Web renderer.
        vec3 paper = max(texture(artwork, vec2(0.50, 0.10)).rgb, vec3(0.001));
        vec3 relative = photo / paper;
        float darkness = 1.0 - smoothstep(0.78, 0.92,
            max(relative.r, max(relative.g, relative.b)));
        float leaf = step(1.025, relative.g / max(relative.r, 0.001))
            * step(1.03, relative.g / max(relative.b, 0.001));
        float berry = step(1.09, relative.r / max(relative.g, 0.001))
            * step(1.13, relative.r / max(relative.b, 0.001));
        float pigment = max(leaf, berry) * darkness;
        if (central) {
            float letter_zone = step(0.267, UV.x) * step(UV.x, 0.885)
                * step(0.36, UV.y) * step(UV.y, 0.855);
            float relief = smoothstep(0.02, 0.18, texture(letter_relief, UV).r);
            pigment = max(pigment, relief * letter_zone);
            // Exclude the photograph's bottom green sliver; use the existing
            // single, solid-colour green strip below the continuous milk wall.
            pigment *= 1.0 - step(0.963, UV.y);
        }
        if (pigment < 0.15) {
            discard;
        }
        // Preserve the original opaque green leaves, stems, burgundy berries
        // and bronze letters. Do not mix their colour with the milk background.
        ALBEDO = photo;
    }
    ROUGHNESS = plain_panel ? .19 : .46;
    METALLIC = plain_panel ? .04 : 0.0;
    EMISSION = plain_panel ? enamel.rgb * .13 : vec3(0.0);
}
