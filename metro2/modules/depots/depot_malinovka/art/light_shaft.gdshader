shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;
uniform vec4 beam_color : source_color = vec4(1.0,0.71,0.38,1.0);
uniform float density = 0.055;
void fragment(){
    float facing=pow(abs(dot(normalize(NORMAL),normalize(VIEW))),1.7);
    float axial=smoothstep(0.0,0.10,UV.y)*pow(1.0-UV.y,0.65);
    ALBEDO=beam_color.rgb;
    ALPHA=density*facing*axial;
}
