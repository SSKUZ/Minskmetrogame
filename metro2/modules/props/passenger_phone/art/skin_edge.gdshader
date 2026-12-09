shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, depth_draw_never;
uniform sampler2D skin_photo : source_color, filter_linear_mipmap_anisotropic;
void fragment(){
    vec4 photo=texture(skin_photo,UV);
    // Suppress JPEG background fringes without cutting away skin or cuff highlights.
    float coverage=smoothstep(0.018,0.065,max(photo.r,max(photo.g,photo.b)));
    ALBEDO=photo.rgb;
    ALPHA=coverage;
}
