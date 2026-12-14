shader_type spatial;
uniform vec4 base_color : source_color = vec4(0.7,0.68,0.63,1.0);
uniform int finish = 0;
uniform float base_roughness = 0.65;
varying vec3 world_p;
varying vec3 world_n;
float hash3(vec3 p){p=fract(p*0.1031);p+=dot(p,p.yzx+33.33);return fract((p.x+p.y)*p.z);}
float noise3(vec3 p){
    vec3 i=floor(p),f=fract(p);f=f*f*(3.0-2.0*f);
    return mix(mix(mix(hash3(i),hash3(i+vec3(1,0,0)),f.x),mix(hash3(i+vec3(0,1,0)),hash3(i+vec3(1,1,0)),f.x),f.y),
    mix(mix(hash3(i+vec3(0,0,1)),hash3(i+vec3(1,0,1)),f.x),mix(hash3(i+vec3(0,1,1)),hash3(i+vec3(1,1,1)),f.x),f.y),f.z);
}
// Android portal only: derivative filtering removes distant procedural moire.
float filtered_noise3(vec3 p){
    float footprint=max(length(dFdx(p)),length(dFdy(p)));
    return mix(noise3(p),0.5,smoothstep(0.35,1.3,footprint));
}
float microheight(vec3 p){
    return filtered_noise3(p*95.0)*0.45+filtered_noise3(p*220.0)*0.18+filtered_noise3(p*9.0)*0.37;
}
void vertex(){world_p=(MODEL_MATRIX*vec4(VERTEX,1.0)).xyz;world_n=normalize(MODEL_NORMAL_MATRIX*NORMAL);}
void fragment(){
    vec3 p=world_p;
    float fine=microheight(p),broad=filtered_noise3(p*1.9);
    vec3 c=base_color.rgb*(0.90+0.13*broad+0.08*fine);
    float rough=base_roughness;
    if(finish==0){
        float pores=smoothstep(0.79,0.94,filtered_noise3(p*140.0));
        c*=1.0-pores*0.24;
        float form_line=1.0-smoothstep(0.003,0.012,abs(fract(p.y/1.2)-0.5));
        form_line*=1.0-smoothstep(0.01,0.08,fwidth(p.y/1.2));
        c*=1.0-form_line*0.07;
    }else if(finish==1){
        float fired=filtered_noise3(p*vec3(28.0,17.0,3.8));
        c*=0.80+0.28*fired;
        c=mix(c,vec3(0.15,0.11,0.08),smoothstep(0.78,0.95,fine)*0.16);
        rough=0.78+0.12*fine;
    }else if(finish==2){
        float vein=abs(sin(p.x*3.1+p.y*4.5+p.z*2.7+filtered_noise3(p*2.0)*5.5));
        float lace=1.0-smoothstep(0.015,0.065,vein);
        c=mix(c,vec3(0.68,0.69,0.65),lace*0.63);
        c*=0.82+0.23*filtered_noise3(p*45.0);
        rough=0.29+fine*0.10;
    }else if(finish==3){
        float aggregate=smoothstep(0.43,0.75,filtered_noise3(p*85.0));
        c*=0.88+aggregate*0.15;
        float wear=filtered_noise3(p*0.6);
        rough=0.26+wear*0.16;
    }else if(finish==7){
        // Coarser slab soffit: board impressions, laitance and fine concrete pores.
        float board=fract(p.z/0.24);
        float edge=1.0-smoothstep(0.006,0.025,min(board,1.0-board));
        float grain=filtered_noise3(p*vec3(3.0,14.0,65.0));
        float stain=filtered_noise3(p*vec3(0.7,1.0,0.28));
        c=base_color.rgb*(0.82+0.12*grain+0.16*stain)*(1.0-edge*0.11);
        rough=0.84+0.12*fine;
    }else if(finish==5){
        float aggregate=filtered_noise3(p*vec3(70.0,85.0,70.0));
        float casting=filtered_noise3(p*vec3(15.0,0.65,15.0));
        c=base_color.rgb*(0.91+aggregate*0.10+casting*0.07);
        rough=0.65+aggregate*0.13;
    }else if(finish==6){
        float boards=filtered_noise3(p*vec3(4.0,7.0,0.6));
        float pores=smoothstep(0.74,0.91,filtered_noise3(p*110.0));
        float drip=filtered_noise3(p*vec3(1.0,0.32,12.0));
        c=base_color.rgb*(0.84+boards*0.18+fine*0.055)*(1.0-pores*0.13);
        c*=0.96+0.055*drip;
        rough=0.82+fine*0.12;
    }else{
        c=base_color.rgb*(0.97+fine*0.045);
        rough=base_roughness+filtered_noise3(p*35.0)*0.07;
    }
    // A small tangent-space microrelief complements the real brick bevel geometry.
    float dx=microheight(p+vec3(0.002,0,0))-fine;
    float dy=microheight(p+vec3(0,0.002,0.002))-fine;
    NORMAL_MAP=normalize(vec3(-dx*0.45,-dy*0.45,1.0))*0.5+0.5;
    AO=finish==5 ? mix(0.68,1.0,smoothstep(0.15,0.85,p.y)) : 1.0;
    ALBEDO=c;ROUGHNESS=rough;METALLIC=finish==4 ? 0.42 : (finish==2 ? 0.08 : 0.02);
}
