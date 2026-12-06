shader_type spatial;
render_mode blend_mix,depth_draw_never,cull_disabled;
uniform sampler2D ink_map : source_color,filter_linear_mipmap,repeat_disable;
void fragment(){
    vec2 sample_uv=(vec2(18.0,112.0)+UV*vec2(696.0,360.0))/vec2(768.0,512.0);
    vec4 ink=texture(ink_map,sample_uv);
    // Classify original sRGB paint; the sampler itself supplies linear colour for lighting.
    vec3 srgb=pow(max(ink.rgb,vec3(0.0)),vec3(1.0/2.2));
    float high=max(srgb.r,max(srgb.g,srgb.b));
    float low=min(srgb.r,min(srgb.g,srgb.b));
    float luminance=dot(srgb,vec3(.2126,.7152,.0722));
    float dark_ink=1.0-smoothstep(.22,.40,luminance);
    float colour_ink=smoothstep(.12,.28,high-low);
    // White belongs only to the original stencil/TikTok region on the black spray field.
    vec2 source_px=vec2(18.0,112.0)+UV*vec2(696.0,360.0);
    float stencil=step(70.0,source_px.x)*step(source_px.x,680.0)*step(190.0,source_px.y)*step(source_px.y,355.0);
    float white_ink=smoothstep(.62,.80,luminance)*stencil;
    float edge=smoothstep(0.0,.018,UV.x)*smoothstep(0.0,.018,1.0-UV.x)*smoothstep(0.0,.018,UV.y)*smoothstep(0.0,.018,1.0-UV.y);
    float alpha=max(dark_ink,max(colour_ink,white_ink))*edge;
    if(alpha<.025){discard;}
    ALBEDO=ink.rgb;
    ALPHA=alpha;
    ROUGHNESS=.96;
    METALLIC=0.0;
    SPECULAR=.05;
}
