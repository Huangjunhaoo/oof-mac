// Offline short-take handoffs. After the second, 15 ms marker has ended,
// only the first take can account for energy in the solo monitor.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

enum { Rate=48000,Step=6000,Length=16000,Marker=720,End=Step+4000 };
static float pcm[Length],tick[Marker],l[End],r[End];

static DSP*fixture(int hz,int decay,int spread){
    DSP*d=sprout_new();assert(d);
    float at[]={0,1/16.f},level[]={.85f,.85f};
    for(int i=0;i<Marker;i++)tick[i]=.3f*sinf(6.2831853f*hz*i/Rate);
    for(int i=0;i<2;i++)assert(sprout_add(d,tick,tick,Marker,Rate,0));
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,2,at,level));
    sprout_prepare(d);sprout_material_mix(d,100,1);sprout_material_style(d,0);
    for(int i=0;i<Length;i++)
        pcm[i]=.6f*sinf(6.2831853f*hz*i/Rate)*(decay?expf(-i/4200.f):1);
    assert(sprout_material(d,pcm,Length,Rate,11));
    assert(sprout_material(d,tick,Marker,Rate,12));
    sprout_material_spread(d,spread);
    sprout_material_exclude(d,2);
    sprout_reset(d);
    return d;
}
static void play(DSP*d,int start,int end){
    for(int i=start;i<end;i+=137)sprout_run(d,end-i<137?end-i:137,l+i,r+i);
    for(int i=start;i<end;i++)assert(isfinite(l[i]) && isfinite(r[i]));
    assert(sprout_material_hits(d)==2);
}
static double energy(int from,int to){
    double sum=0;
    for(int i=Step+from;i<Step+to;i++)sum+=l[i]*l[i]+r[i]*r[i];
    return sum;
}
static void handoff(int hz,int decay){
    DSP*d=fixture(hz,decay,0);
    play(d,0,End);
    assert(energy(-480,0)>.01 && energy(192,480)>.01);
    if(!decay)assert(energy(Marker,4000)==0);
    else{
        assert(energy(Marker,960)>.001);
        if(hz==80)assert(energy(1200,4000)==0);
        else{
            double a=energy(840,1200),b=energy(1680,2040),c=energy(2520,2880);
            assert(a>b && b>c && c>.0001 && energy(3360,4000)==0);
        }
    }
    sprout_free(d);
}
static void cut(int action){
    DSP*d=fixture(400,1,100);
    int at=Step+1200;
    play(d,0,at);
    assert(energy(960,1200)>.001);
    if(action==0){assert(sprout_dub_undo_slot(d,0,0)==1);}
    if(action==1){sprout_material_style(d,3);sprout_material_density(d,0);}
    if(action==2)sprout_dub_levels(d,0,100);
    play(d,at,End);
    assert(energy(1200,1260)>0 && energy(1200+(action==2?480:192),4000)==0);
    sprout_free(d);
}
int main(void){
    handoff(400,1);handoff(80,1);handoff(400,0);
    for(int i=0;i<3;i++)cut(i);
    puts("PASS: short drum tails, tighter bass, steady retrigger, Spread undo, manual zero and mute");
    return 0;
}
