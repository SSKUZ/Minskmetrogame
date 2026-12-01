shader_type spatial;
render_mode cull_disabled;
uniform sampler2D artwork : source_color, filter_linear_mipmap_anisotropic;
uniform sampler2D letter_relief : filter_linear_mipmap;
uniform sampler2D wall_finish : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec2 crop = vec2(0.0,1.0);
uniform bool central = false;
uniform bool plain_panel = false;
uniform bool flip_pattern = false;
uniform float panel_width = 1.32;
uniform vec4 lower_green : source_color = vec4(0.314,0.404,0.235,1.0);
void fragment(){
    vec3 finish=texture(wall_finish,vec2(UV.x*panel_width,UV.y*2.06)).rgb;
    ALBEDO=finish;
    if(!plain_panel){
        vec2 sample_uv=UV;
        if(!central){
            sample_uv.x=mix(crop.x,crop.y,flip_pattern ? 1.0-UV.x : UV.x);
            sample_uv.y=UV.y*0.963;
        }
        vec3 photo=texture(artwork,sample_uv).rgb;
        float brightness=dot(photo,vec3(0.2126,0.7152,0.0722));
        float green_ink=smoothstep(1.05,1.30,(photo.g+0.003)/(photo.r+0.003))*(1.0-smoothstep(0.25,0.50,photo.g));
        float brown_ink=smoothstep(1.18,1.40,(photo.r+0.003)/(photo.g+0.003))*(1.0-smoothstep(0.20,0.29,brightness));
        float dark_ink=1.0-smoothstep(0.07,0.16,brightness);
        float pigment=clamp(max(max(green_ink,brown_ink),dark_ink),0.0,1.0);
        // Keep the same enamel everywhere; only paint, birds and letters use the photo.
        if(central && UV.x>0.267 && UV.x<0.885 && UV.y>0.44 && UV.y<0.855){
            float wood_mask=smoothstep(0.03,0.25,texture(letter_relief,UV).r);
            pigment=max(pigment,wood_mask);
            vec3 wood=photo*vec3(0.43,0.31,0.24);
            wood*=0.97+0.03*sin(UV.y*680.0+sin(UV.x*75.0)*2.0);
            photo=mix(photo,wood,wood_mask);
        }
        ALBEDO=mix(finish,photo,pigment);
        if(central && UV.y>0.874) ALBEDO=lower_green.rgb;
    }
    ROUGHNESS=0.46;
    METALLIC=0.03;
}
