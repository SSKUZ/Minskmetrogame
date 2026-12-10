shader_type canvas_item;
render_mode unshaded;
uniform vec2 rect_size = vec2(480.0,340.0);
uniform vec2 image_size = vec2(1024.0,768.0);
uniform vec2 focus = vec2(0.5);
uniform bool preserve_portrait = false;
uniform float radius = 20.0;
varying vec4 item_tint;
void vertex() { item_tint = COLOR; }
void fragment() {
    float cover_scale = max(rect_size.x/image_size.x,rect_size.y/image_size.y);
    vec2 crop = rect_size/(image_size*cover_scale);
    vec2 cover_uv = UV*crop+(vec2(1.0)-crop)*focus;
    vec4 sample_color = texture(TEXTURE,cover_uv);
    if (preserve_portrait) {
        float contain_scale = min(rect_size.x/image_size.x,rect_size.y/image_size.y);
        vec2 visible = image_size*contain_scale/rect_size;
        vec2 inset_uv = (UV-(vec2(1.0)-visible)*0.5)/visible;
        vec4 full_image = texture(TEXTURE,clamp(inset_uv,vec2(0.0),vec2(1.0)));
        float inside = step(0.0,inset_uv.x)*step(inset_uv.x,1.0)*step(0.0,inset_uv.y)*step(inset_uv.y,1.0);
        sample_color = mix(sample_color*vec4(0.22,0.29,0.34,1.0),full_image,inside);
    }
    vec2 p = (UV-vec2(0.5))*rect_size;
    vec2 q = abs(p)-rect_size*0.5+vec2(radius);
    float distance_to_edge = length(max(q,vec2(0.0)))+min(max(q.x,q.y),0.0)-radius;
    sample_color.a *= 1.0-smoothstep(-1.0,1.0,distance_to_edge);
    float shade = smoothstep(0.40,1.0,UV.y);
    sample_color.rgb *= mix(vec3(1.0),vec3(0.025,0.055,0.085),shade*0.96);
    COLOR = sample_color * item_tint;
}
