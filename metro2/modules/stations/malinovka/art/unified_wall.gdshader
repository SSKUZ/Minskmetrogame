shader_type spatial;
render_mode cull_disabled;
uniform sampler2D artwork : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D wall_finish : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec2 crop = vec2(0.0,1.0);
uniform bool central = false;
uniform bool flip_pattern = false;
uniform float panel_width = 1.32;
uniform vec4 lower_green : source_color = vec4(0.314,0.404,0.235,1.0);
void fragment(){
    vec2 sample_uv=UV;
    if(!central){
        sample_uv.x=mix(crop.x,crop.y,flip_pattern ? 1.0-UV.x : UV.x);
        sample_uv.y=UV.y*0.963;
    }
    vec3 photo=texture(artwork,sample_uv).rgb;
    // The paint and bronze remain photographic. Only the empty enamel is unified.
    float cream=smoothstep(0.32,0.42,photo.r)*smoothstep(0.29,0.39,photo.g)*smoothstep(0.15,0.23,photo.b);
    float neutral=1.0-smoothstep(0.11,0.22,abs(photo.r-photo.g));
    float enamel=cream*neutral;
    vec3 finish=texture(wall_finish,vec2(UV.x*panel_width,UV.y*2.06)).rgb;
    ALBEDO=mix(photo,finish,enamel);
    if(central && UV.y>0.874) ALBEDO=lower_green.rgb;
    ROUGHNESS=0.41;
    METALLIC=0.12;
}
