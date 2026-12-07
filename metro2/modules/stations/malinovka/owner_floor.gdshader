shader_type spatial;
uniform sampler2D stone : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float grid_strength=.15;
uniform float tone=1.0;
uniform bool vertical_stone=false;
varying vec3 world_p;
varying vec3 world_n;
float hash2(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float noise2(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.0-2.0*f);return mix(mix(hash2(i),hash2(i+vec2(1,0)),f.x),mix(hash2(i+vec2(0,1)),hash2(i+vec2(1,1)),f.x),f.y);}
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;world_n=normalize(MODEL_NORMAL_MATRIX*NORMAL);}
void fragment(){
    vec2 q=world_p.xz;
    if(vertical_stone && abs(world_n.y)<.5){q=vec2(dot(world_p.xz,abs(world_n.zx)),world_p.y);}
    vec3 grain=texture(stone,q/.60).rgb;
    float l=dot(grain,vec3(.2126,.7152,.0722));
    float footprint=max(fwidth(q.x),fwidth(q.y));
    float detail=1.0-smoothstep(.008,.025,footprint);
    float wear=noise2(q*1.4)*.50+noise2(q*7.0)*.30+mix(.5,noise2(q*29.0),detail)*.20;
    vec3 beige=mix(grain,vec3(max(l,.38))*vec3(1.15,1.055,.90),.84);
    vec2 grid=fract((q+vec2(10.17,12.888))/.60);
    vec2 edge=min(grid,1.0-grid)*.60;
    // Coverage shrinks as a seam becomes subpixel; derivatives never turn it
    // into an ever-wider black band at the far end of the platform.
    float aa=max(footprint*.5,.00025);
    float width=.0012;
    float joint=(1.0-smoothstep(max(0.0,width-aa),width+aa,min(edge.x,edge.y)))
        *min(1.0,width/aa)*(1.0-smoothstep(.012,.05,footprint));
    ALBEDO=tone*beige*(.96+.10*wear)*(1.0-grid_strength*joint);
    EMISSION=ALBEDO*.065;
    ROUGHNESS=.26+.10*wear;SPECULAR=.65;
}
