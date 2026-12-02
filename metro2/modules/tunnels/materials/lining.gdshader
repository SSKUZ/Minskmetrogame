shader_type spatial;
render_mode ambient_light_disabled, cull_disabled, diffuse_burley;
varying vec3 local_p;
void vertex() { local_p = VERTEX; }
float hash(vec2 p) { return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453); }
float noise(vec2 p) { vec2 i=floor(p),f=fract(p); f=f*f*(3.0-2.0*f); return mix(mix(hash(i),hash(i+vec2(1,0)),f.x),mix(hash(i+vec2(0,1)),hash(i+1.0),f.x),f.y); }
void fragment() {
    if (dot(NORMAL,VIEW)<0.0) NORMAL=-NORMAL;
    // Metre coordinates stay attached to the lining through pooling and bends.
    vec2 p = vec2(local_p.z,local_p.y);
    float grain = noise(p*84.0);
    float panels = hash(floor(p/vec2(2.0,1.15)));
    vec2 edge = abs(fract(p/vec2(2.0,1.15)+0.5)-0.5);
    float seam = 1.0-smoothstep(0.004,0.015,min(edge.x,edge.y));
    float streak = smoothstep(0.62,0.88,noise(vec2(p.x*3.2,p.y*.19)))*0.065;
    float lower = (1.0-smoothstep(.15,1.6,p.y))*.055;
    float tone = .29+panels*.055+(grain-.5)*.045-streak-lower-seam*.055;
    ALBEDO = vec3(tone*1.04,tone*1.015,tone*.94);
    ROUGHNESS = .91-streak*.65;
    METALLIC = 0.0;
    NORMAL_MAP = normalize(vec3((noise(p*84.0+vec2(.01,0))-grain)*.32,(noise(p*84.0+vec2(0,.01))-grain)*.32,1.0))*.5+.5;
    NORMAL_MAP_DEPTH = .26;
}
