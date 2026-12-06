shader_type spatial;
// Original owner photo is preserved intact. Sample only its stone strip;
// the oblique boundaries below exclude the cream panels, track and phone borders.
uniform sampler2D stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
varying vec3 world_p;
void vertex() { world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz; }
void fragment() {
    vec2 uv=world_p.zy/vec2(1.0,.50);
    // Mirrored repeats meet continuously without adding artificial black grout.
    uv=1.0-abs(fract(uv*.5)*2.0-1.0);
    float x=mix(.05,.95,uv.x);
    float top=mix(.490,.345,uv.x);
    float bottom=mix(.540,.465,uv.x);
    vec3 grain=texture(stone,vec2(x,mix(top,bottom,uv.y))).rgb;
    ALBEDO=grain*.96+vec3(.012);
    ROUGHNESS=.48; SPECULAR=.42;
}
