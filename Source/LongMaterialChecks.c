// Offline Quick Cook probes. Check the rendered signal, including the gaps
// between short attacks, rather than inferring sustain from role counts.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Rate=48000, Step=6000, LongRole=3, Short=1920, Max=3*Rate };
static float tone[2*Max],tick[Short],padded[Rate],l[Max+2400],r[Max+2400];

static DSP *fixture(int bpm,int hits){
    DSP*d=sprout_new();assert(d);
    float at[8],level[8];
    for(int i=0;i<hits;i++){
        assert(sprout_add(d,tick,tick,Short,Rate,0));
        at[i]=i/16.f;level[i]=.85f;
    }
    sprout_set(d,0,10*bpm);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,hits,at,level));
    sprout_prepare(d);sprout_material_mix(d,100,1);sprout_material_style(d,0);
    return d;
}
static void render(DSP*d,int frames){
    sprout_reset(d);
    for(int i=0;i<frames;i+=239)sprout_run(d,frames-i<239?frames-i:239,l+i,r+i);
    for(int i=0;i<frames;i++)assert(isfinite(l[i]) && isfinite(r[i]));
}
static double energy(const float*x,int at,int n){
    double e=0;
    for(int i=at;i<at+n;i++)e+=x[i]*x[i];
    return e;
}
static void length(int bpm,int frames){
    DSP*d=fixture(bpm,1);
    // The input runs at 96 kHz. The output always runs at 48 kHz.
    assert(sprout_material(d,tone,2*frames,2*Rate,10));
    assert(sprout_material_count(d,LongRole)==1);
    int end=120*Rate/bpm;
    if(frames<end)end=frames;
    render(d,end+2400);
    assert(sprout_material_hits(d)==1 && sprout_material_last(d)==LongRole);
    assert(!sprout_material_holding(d));
    assert(energy(l,end-2400,960)>.1 && energy(l,end+240,2000)==0);
    // Truncation inside a sustained tone needs an edge ramp.
    for(int i=end-960;i<=end+240;i++)assert(fabsf(l[i]-l[i-1])<.025f);
    sprout_free(d);
}
static void overlap(int isolate){
    DSP*d=fixture(120,8);
    // Eight attacks during the first two beats, then two empty beats.
    assert(sprout_material(d,tone,2*Max,2*Rate,11));
    render(d,9*Step);
    assert(sprout_material_hits(d)==1);
    assert(energy(l,7*Step+3600,960)>.1 && energy(l,8*Step+480,4800)==0);
    assert(sprout_material(d,tick,Short,Rate,12));
    render(d,9*Step);
    assert(sprout_material_hits(d)>1);
    // At 200 Hz the sustained signal crosses zero 8 times in 20 ms.
    // The 2.4 kHz marker must also be audible within that same sustain.
    int crossings=0;
    for(int i=Step+480;i<Step+1440;i++)crossings+=l[i-1]<0 && l[i]>=0;
    assert(crossings>20);
    for(int i=0;i<8;i++)assert(energy(l,i*Step+3600,960)>.1);
    // Delayed voices may still be reading the long PCM through the last
    // short attack. Undo while sounding, before any further onsets.
    sprout_material_spread(d,100);
    // Isolate the held voice's release once. Then repeat with stereo
    // processing on both slots to prove the other square stays audible.
    if(isolate)sprout_material_exclude(d,2);
    render(d,7*Step+3600);
    assert(energy(l,7*Step+2400,960)+energy(r,7*Step+2400,960)>.1);
    assert(sprout_material_holding(d));
    assert(sprout_dub_undo_slot(d,0,0)==1);
    sprout_run(d,2400,l,r);
    assert(!sprout_material_holding(d));
    double residue=energy(l,480,720)+energy(r,480,720);
    if(isolate)assert(residue==0);
    else if(residue>0){
        // A wide 2.4 kHz copy in slot 2 can outlast the 75 ms undo
        // point. It repeats after 20 samples; the 200 Hz voice does not.
        double difference=0;
        for(int i=480;i<1200;i++){
            float a=l[i]-l[i+20],b=r[i]-r[i+20];
            difference+=a*a+b*b;
        }
        printf("Surviving slot 2: energy %.5f, one-period difference %.5f\n",residue,difference/residue);
        assert(difference<.025*residue);
    }
    assert(energy(l,1800,600)+energy(r,1800,600)==0);
    assert(sprout_dub_mask(d,0)==2 && !sprout_material_count(d,LongRole));
    sprout_free(d);
}
static void smart(void){
    DSP*d=fixture(120,8);
    // A run of short strokes resolves into the space after the last one.
    sprout_material_style(d,1);
    assert(sprout_material(d,tick,Short,Rate,12));
    assert(sprout_material(d,tone,2*Max,2*Rate,13));
    render(d,9*Step);
    assert(sprout_material_hits(d)==8);
    for(int i=0;i<7;i++)assert(energy(l,i*Step+3600,960)==0);
    assert(energy(l,8*Step+480,4800)>.1);
    // Zero manual density still quickly releases the held voice.
    render(d,7*Step+480);
    assert(sprout_material_holding(d));
    sprout_material_style(d,3);sprout_material_density(d,0);
    sprout_run(d,1200,l,r);
    assert(!sprout_material_holding(d));
    assert(energy(l,480,720)+energy(r,480,720)==0);
    sprout_free(d);
}
static void history(void){
    DSP*d=fixture(120,1);
    assert(!sprout_material(d,tone,Max+1,Rate,20));
    assert(sprout_material(d,tone,2*Max,2*Rate,21));
    assert(sprout_dub_begin(d,22,0,0));
    assert(sprout_material(d,padded,Rate,Rate,22));
    assert(sprout_dub_finish(d,22,1));
    // One second of storage, only 40 ms of signal.
    assert(!sprout_material_count(d,LongRole));
    assert(sprout_material_count(d,0)+sprout_material_count(d,1)+sprout_material_count(d,2)==1);
    DSP*next=fixture(120,1);
    sprout_dub_move(d,next);sprout_free(d);
    assert(sprout_dub_undo_slot(next,0,0)==2);
    assert(sprout_material_count(next,LongRole)==1);
    DubPreview*p=sprout_dub_preview(next,0,0);assert(p);
    sprout_dub_clear(next);sprout_free(next);
    // A private dry preview keeps the original beyond the playback gate.
    sprout_preview_mono(p,l,Max);
    assert(energy(l,Max-2400,960)>.1);
    sprout_preview_free(p);
}
// Trigger a three-second source off the beat. At 120 BPM the pan
// must cross in the audible second, before the two-beat gate closes.
static double balance(int start){
    double a=energy(l,start,1200),b=energy(r,start,1200);
    assert(a+b>0);
    return (b-a)/(a+b);
}
static void travel(void){
    enum { Start=Step*3, End=Start+Rate, Count=End+1200 };
    static float beforeL[Count],beforeR[Count];
    DSP*d=sprout_new();assert(d);
    assert(sprout_add(d,tick,tick,Short,Rate,0));
    float at=3/16.f,level=.85f;
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,1,&at,&level));
    sprout_prepare(d);sprout_material_mix(d,100,1);sprout_material_style(d,0);
    for(int i=0;i<Max;i++)tone[i]=.24f*sinf(6.2831853f*(i%120)/120.f);
    assert(sprout_material(d,tone,Max,Rate,8));
    assert(sprout_material_count(d,LongRole)==1);
    sprout_material_spread(d,64);
    int from[2]={0};
    for(int i=0;i<12;i++){
        sprout_set_performance(d,666+i);
        render(d,Count);
        double a=balance(Start+1200),b=balance(End-2400);
        if(a*b>=-.1)continue;
        from[a>0]++;
        memcpy(beforeL,l,sizeof beforeL);memcpy(beforeR,r,sizeof beforeR);
        sprout_reset(d);
        for(int k=0;k<Count;k+=97)sprout_run(d,Count-k<97?Count-k:97,l+k,r+k);
        assert(!memcmp(beforeL,l,sizeof beforeL) && !memcmp(beforeR,r,sizeof beforeR));
        assert(energy(l,End+240,960)+energy(r,End+240,960)==0);
    }
    assert(from[0] && from[1]);
    sprout_free(d);
    puts("PASS: long voice travels in both directions inside two beats, Q repeats across block sizes");
}
int main(void){
    for(int i=0;i<2*Max;i++)tone[i]=.32f*sinf(6.2831853f*(i%480)/480.f);
    for(int i=0;i<Short;i++)padded[i]=tick[i]=.32f*sinf(6.2831853f*(i%20)/20.f);
    length(120,30000);length(120,Max);length(180,Max);
    length(40,Max);length(240,Max);
    overlap(1);overlap(0);smart();history();travel();
    puts("PASS: sustained material, natural tail, two-beat gate, overlapping hits, Spread, slot undo and dry preview");
    return 0;
}
