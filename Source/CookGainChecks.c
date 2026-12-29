// Public render path only. Alternate an A pulse on the left and a B pulse on
// the right. The shared palette must still follow both with either fader down.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Step=6000,Bar=16*Step,Window=2*Step,Hits=Bar/Window };
typedef struct {float l[Bar],r[Bar];} Stereo;
static Stereo out,dry,solo;
static float take[2*Bar],combined[2*Bar];
static DSP *lane(int second,int shots){
    DSP*d=sprout_new();assert(d);
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,shots);sprout_set(d,12,16);sprout_set(d,31,16);
    float pulse[Step]={0},quiet[Step]={0},p[4],v[4];
    int count=shots?4:16;
    for(int j=0;j<count;j++){
        // Loop detection needs a leading silence, one-shots have exact attacks.
        if(shots){p[j]=(4*j+2*second)/16.f;v[j]=.8f;}
        float level=shots || j%4==2*second ? (second?.25f:.16f):0;
        for(int k=0;k<540;k++)pulse[k+(shots?0:320)]=level*(1.f-k/540.f);
        assert(sprout_add(d,second?quiet:pulse,second?pulse:quiet,shots?540:Step,48000,0));
    }
    if(shots)assert(sprout_phrase(d,1,count,p,v));
    sprout_prepare(d);
    return d;
}
static void run(DSP*a,DSP*b,int ga,int gb,int mix,int listen,int moving){
    sprout_track_gain(a,ga);sprout_track_gain(b,gb);
    sprout_material_mix(a,mix,listen);
    sprout_reset(a);
    int block=moving?120:257;
    for(int i=0;i<Bar;i+=block){
        if(moving){
            // Cross several actual attacks during the 240-frame gain ramps.
            // One-shots start at 0, loops at +320 within each window.
            if(i%Window==Window-120 || i%Window==240){
                int rise=i%Window==Window-120;
                sprout_track_gain(a,rise?100:0);
                sprout_track_gain(b,rise?29:0);
            }
        }
        sprout_run(a,Bar-i<block?Bar-i:block,out.l+i,out.r+i);
    }
    assert(sprout_saved_frames(a)==Bar && sprout_copy(a,take,Bar)==Bar);
    for(int i=0;i<Bar;i++){
        assert(isfinite(out.l[i]) && isfinite(out.r[i]));
        if(!listen)assert(take[2*i]==out.l[i] && take[2*i+1]==out.r[i]);
    }
}
static void exercise(int oneA,int oneB){
    DSP*a=lane(0,oneA),*b=lane(1,oneB);
    sprout_pair(a,b);
    sprout_material_style(a,0);
    run(a,b,0,0,58,0,0);
    assert(!sprout_material_hits(a));
    for(int i=0;i<Bar;i++)assert(!out.l[i] && !out.r[i]);
    run(a,b,100,100,58,0,0);dry=out;
    for(int j=0;j<Hits;j++){
        float peak=0;
        for(int i=j*Window;i<(j+1)*Window;i++){
            peak=fmaxf(peak,fabsf((j%2?dry.r:dry.l)[i]));
            assert(!(j%2?dry.l:dry.r)[i]);
        }
        assert(peak>.03f);
    }
    float sample[2800];
    for(int i=0;i<2800;i++)sample[i]=.22f*sinf(i*.055f);
    assert(sprout_material(a,sample,2800,48000,8));
    sprout_material_spread(a,64);
    run(a,b,100,100,58,0,0);
    assert(sprout_material_hits(a)==Hits);
    memcpy(combined,take,sizeof take);
    run(a,b,100,100,58,1,0);solo=out;
    assert(!memcmp(combined,take,sizeof take));
    for(int j=0;j<Hits;j++){
        // The initial monitor crossfade and dry pulse have expired.
        float energy=0;
        for(int i=j*Window+1900;i<j*Window+2700;i++)
            energy+=solo.l[i]*solo.l[i]+solo.r[i]*solo.r[i];
        assert(energy>.05f);
    }
    const int gains[][2]={{0,0},{0,100},{100,0},{2,37},{63,1}};
    for(int j=0;j<sizeof gains/sizeof *gains;j++){
        int ga=gains[j][0],gb=gains[j][1];
        run(a,b,ga,gb,58,0,0);
        assert(sprout_material_hits(a)==Hits);
        for(int i=0;i<Bar;i++){
            // Both export channels equal the unchanged overlay plus just
            // the fader-scaled dry component, far below the safety knee.
            float l=combined[2*i]-dry.l[i],r=combined[2*i+1]-dry.r[i];
            assert(fabsf(out.l[i]-(l+ga*.01f*dry.l[i]))<1.e-6f);
            assert(fabsf(out.r[i]-(r+gb*.01f*dry.r[i]))<1.e-6f);
        }
    }
    run(a,b,100,100,58,1,1);
    assert(sprout_material_hits(a)==Hits);
    for(int i=2048;i<Bar;i++)assert(out.l[i]==solo.l[i] && out.r[i]==solo.r[i]);
    run(a,b,0,0,29,0,0);
    for(int i=2048;i<Bar;i++)assert(out.l[i]==solo.l[i]*.5f && out.r[i]==solo.r[i]*.5f);
    sprout_dub_levels(a,0,0);run(a,b,0,0,58,0,0);
    for(int i=0;i<Bar;i++)assert(!out.l[i] && !out.r[i]);
    sprout_dub_levels(a,100,100);run(a,b,100,100,0,0,0);
    assert(!sprout_material_hits(a) && !memcmp(&dry,&out,sizeof out));
    // A real rest still removes triggers. This also covers a missing B.
    sprout_set(b,1,0);run(a,b,0,0,58,0,0);
    assert(sprout_material_hits(a)==Hits/2);
    sprout_set(a,1,0);run(a,b,0,0,58,0,0);
    assert(!sprout_material_hits(a));
    for(int i=0;i<Bar;i++)assert(!out.l[i] && !out.r[i]);
    sprout_pair(a,NULL);sprout_set(a,1,100);
    run(a,b,0,0,58,0,0);
    assert(sprout_material_hits(a)==Hits/2);
    float peak=0;
    for(int i=0;i<Bar;i++)peak=fmaxf(peak,fabsf(out.l[i])+fabsf(out.r[i]));
    assert(peak>.01f);
    sprout_free(b);sprout_free(a);
    printf("PASS: %s A + %s B, 8 interleaved triggers, zero and moving faders, Quick Cook gain, palette mute, solo and stereo export\n",
           oneA?"shot":"loop",oneB?"shot":"loop");
}
// With Q off, lowering the faders must not erase the dialogue history.
// Compare both lanes' decisions and the actual resulting Quick Cook audio.
static void evolving(void){
    enum {Bars=6};
    static Stereo reference[Bars];
    uint64_t seeds[2][Bars];
    int hits[Bars];
    DSP *a=lane(0,0),*b=lane(1,0);
    sprout_pair(a,b);
    float sample[4800];
    for(int i=0;i<4800;i++)sample[i]=.22f*sinf(i*.055f);
    assert(sprout_material(a,sample,4800,48000,8));
    sprout_material_style(a,1);sprout_material_mix(a,64,1);
    sprout_material_spread(a,72);sprout_material_variation(a,58);
    for(int mute=0;mute<2;mute++){
        for(int k=0;k<2;k++){
            DSP*d=k?b:a;
            sprout_set(d,1,79);sprout_set(d,2,59);sprout_set(d,3,100);
            sprout_set(d,6,0);sprout_set(d,8,k?17891:91763);
            sprout_track_gain(d,mute?0:100);
        }
        sprout_reset(a);
        for(int bar=0;bar<Bars;bar++){
            int block=mute?227:371;
            for(int i=0;i<Bar;i+=block)
                sprout_run(a,Bar-i<block?Bar-i:block,out.l+i,out.r+i);
            for(int k=0;k<2;k++){
                uint64_t seed=sprout_performance(k?b:a);
                if(!mute)seeds[k][bar]=seed;
                else assert(seed==seeds[k][bar]);
            }
            if(!mute){
                reference[bar]=out;hits[bar]=sprout_material_hits(a);
                assert(hits[bar]>(bar?hits[bar-1]:0));
            }else{
                assert(hits[bar]==sprout_material_hits(a));
                int skip=bar?0:2048;
                size_t n=(Bar-skip)*sizeof(float);
                assert(!memcmp(out.l+skip,reference[bar].l+skip,n));
                assert(!memcmp(out.r+skip,reference[bar].r+skip,n));
            }
        }
    }
    for(int k=0;k<2;k++)assert(seeds[k][0]!=seeds[k][1]);
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
    printf("PASS: six unlocked bars, evolution on both lanes, %d identical Quick Cook hits and stereo playback at 100 and 0\n",hits[Bars-1]);
}
// Pausing the palette must not pause, shift or fade either drum lane,
// the shared U mix, or the phrase returning to the master.
static void pause_palette(void){
    DSP*a=lane(0,0),*b=lane(1,0);
    sprout_pair(a,b);
    sprout_material_style(a,0);
    float layer[9000],bed[Bar];
    for(int i=0;i<9000;i++)layer[i]=.17f*sinf(.063f*i);
    for(int i=0;i<Bar;i++)bed[i]=.055f*cosf(.011f*i);
    assert(sprout_loop_load(a,bed,bed,Bar,48000,1));
    sprout_loop_controls(a,1,66,100,0,0);
    run(a,b,100,100,58,0,0);dry=out;
    assert(sprout_material(a,layer,9000,48000,8));
    sprout_material_spread(a,59);
    sprout_material_playback(a,0);
    run(a,b,100,100,58,1,0);
    assert(!sprout_material_hits(a) && !memcmp(&out,&dry,sizeof out));
    sprout_material_mix(a,58,0);sprout_material_playback(a,1);
    sprout_reset(a);
    const int pause=2200,resume=4*Window-900;
    sprout_run(a,pause,out.l,out.r);
    assert(sprout_material_hits(a)==1);
    sprout_material_playback(a,0);
    sprout_run(a,resume-pause,out.l+pause,out.r+pause);
    assert(sprout_material_hits(a)==1);
    for(int i=pause+192;i<resume;i++)assert(out.l[i]==dry.l[i] && out.r[i]==dry.r[i]);
    sprout_material_playback(a,1);
    sprout_run(a,Bar-resume,out.l+resume,out.r+resume);
    assert(sprout_material_hits(a)==5 && sprout_dub_layers(a)==1);
    for(int i=resume;i<4*Window;i++)assert(out.l[i]==dry.l[i] && out.r[i]==dry.r[i]);
    assert(sprout_loop_phase(a)>.9999f);
    assert(sprout_copy(a,take,Bar)==Bar);
    for(int i=0;i<Bar;i++)assert(out.l[i]==take[2*i] && out.r[i]==take[2*i+1]);
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
    puts("PASS: material pause, 4 ms release, A/B and phrase null, exact in-time resume and stereo export");
}
int main(void){
    pause_palette();
    for(int a=0;a<=1;a++)for(int b=0;b<=1;b++)exercise(a,b);
    evolving();
    return 0;
}
