shader_type spatial;
render_mode cull_disabled;
uniform vec4 grey : source_color = vec4(.455,.467,.443,1.0);
uniform float stripe_pitch_m = .24;
varying float station_z;
void vertex() { station_z=(MODEL_MATRIX*vec4(VERTEX,1.0)).z; }
void fragment() {
    float phase=fract((station_z+8.0)/stripe_pitch_m);
    float distance_m=min(phase,1.0-phase)*stripe_pitch_m;
    float aa=max(fwidth(station_z),.0005);
    float stripe=1.0-smoothstep(.0015,.0025+aa,distance_m);
    ALBEDO=grey.rgb*(1.0-.075*stripe);
    METALLIC=.48;
    ROUGHNESS=.28+.035*stripe;
    SPECULAR=.56;
}
