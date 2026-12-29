// Public audio path. Same palette, same downbeat, different space ahead.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Rate=48000, Step=6000, Bar=16*Step, Short=1920, LongRole=3 };
static float tick[Short],tone[Rate*2];
typedef struct {float left[Bar],right[Bar];} Render;
static Render reference,out;

static DSP* lane(int first,int count){
    DSP*d=sprout_new();assert(d);
    float at[8],velocity[8];
    for(int j=0;j<count;j++){
        at[j]=(first+j)/16.f;velocity[j]=.85f;
        assert(sprout_add(d,tick,tick,Short,Rate,0));
    }
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,count,at,velocity));
    sprout_prepare(d);
    return d;
}
static DSP* main_lane(int hits){
    DSP*d=lane(0,hits);
    sprout_material_style(d,1);sprout_material_mix(d,100,1);
    assert(sprout_material(d,tick,Short,Rate,12));
    assert(sprout_material(d,tone,2*Rate,Rate,13));
    assert(sprout_material_count(d,LongRole)==1);
    return d;
}
static void run(DSP*d,int block,int reset){
    if(reset)sprout_reset(d);
    for(int i=0;i<Bar;i+=block)
        sprout_run(d,Bar-i<block?Bar-i:block,out.left+i,out.right+i);
    for(int j=0;j<Bar;j++)assert(isfinite(out.left[j]) && isfinite(out.right[j]));
}
// Measure between attacks, well after the short marker has expired.
static double tail(int step){
    double e=0;
    for(int j=step*Step+3600;j<step*Step+4560;j++)
        e+=out.left[j]*out.left[j]+out.right[j]*out.right[j];
    return e;
}
static void dense(DSP*d){
    assert(sprout_material_hits(d)==8 && sprout_material_last(d)==LongRole);
    assert(tail(0)==0 && tail(1)==0 && tail(7)>.1 && tail(10)>.1 && tail(15)==0);
}
static void sparse(DSP*d){
    assert(sprout_material_hits(d)==1 && sprout_material_last(d)==LongRole);
    assert(tail(0)>.1 && tail(6)>.1 && tail(8)==0);
}
// Exercise the same decision from pre-analysed drum loops and one-shots.
static void kit(int shots){
    DSP*d=sprout_new();assert(d);
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,shots);sprout_set(d,12,16);sprout_set(d,31,16);
    float signal[Step]={0};
    for(int i=0;i<16;i++){
        if(i==0)memcpy(signal+(shots?0:320),tick,sizeof tick);
        if(i==8)memset(signal,0,sizeof signal);
        assert(sprout_add(d,signal,signal,Step,Rate,0));
    }
    sprout_prepare(d);sprout_material_style(d,1);sprout_material_mix(d,100,1);
    assert(sprout_material(d,tick,Short,Rate,12));
    assert(sprout_material(d,tone,2*Rate,Rate,13));
    run(d,251,1);dense(d);
    sprout_free(d);
}
static void overlay(void){
    // Only the main bank holds a long note. A short detail should duck
    // its level briefly but must not gate the sustained voice.
    DSP*d=lane(0,2);
    sprout_material_style(d,1);sprout_material_mix(d,100,1);
    assert(sprout_material(d,tone,2*Rate,Rate,13));
    sprout_dub_target(d,1);
    assert(sprout_material(d,tick,Short,Rate,14));
    run(d,237,1);
    assert(sprout_material_hits(d)==2 && tail(1)<tail(0)*.94);
    assert(tail(1)>tail(0)*.50 && tail(4)>tail(0)*.96);
    sprout_free(d);
}
int main(void){
    for(int j=0;j<Short;j++)tick[j]=.32f*sinf(6.2831853f*(j%20)/20.f);
    for(int j=0;j<2*Rate;j++)tone[j]=.32f*sinf(6.2831853f*(j%240)/240.f);
    overlay();kit(0);kit(1);
    DSP*d=main_lane(8);
    run(d,239,1);dense(d);reference=out;
    run(d,239,1);assert(!memcmp(&reference,&out,sizeof out));
    run(d,512,1);assert(!memcmp(&reference,&out,sizeof out));
    // Keep the short groove intact for a lap before repeating the same
    // vowel. The third lap should recover the locked audio exactly.
    run(d,173,0);
    assert(sprout_material_hits(d)==16 && sprout_material_last(d)!=LongRole);
    for(int i=0;i<16;i++)assert(tail(i)==0);
    run(d,113,0);
    assert(sprout_material_hits(d)==24 && sprout_material_last(d)==LongRole);
    for(int j=2048;j<Bar;j++)
        assert(out.left[j]==reference.left[j] && out.right[j]==reference.right[j]);
    // Old manual style maps to adaptive, including its long-note choices.
    sprout_material_style(d,0);run(d,239,1);
    assert(tail(0)==0 && tail(1)>.1);
    sprout_material_style(d,3);sprout_material_density(d,100);run(d,239,1);
    dense(d);
    sprout_free(d);

    DSP*a=main_lane(1),*b=lane(1,7);
    run(a,251,1);sparse(a);
    // A still plays just the downbeat. B fills the seven subdivisions.
    sprout_pair(a,b);run(a,251,1);dense(a);reference=out;
    sprout_track_gain(b,0);run(a,257,1);dense(a);
    assert(!memcmp(&reference,&out,sizeof out));
    sprout_set(b,1,0);run(a,257,1);sparse(a);
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
    puts("PASS: smart sustain fits gaps, locked replay and callback size, legacy style migration, B fader vs density");
    return 0;
}
