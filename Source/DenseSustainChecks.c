// A classified long sound must actually play even without a two-beat gap.
// Exercise the public render path and distinguish both voices by frequency.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Rate=48000, Short=1920, Bars=4, Frames=16*Bars*8000, LongRole=3 };
enum { Together, Main, Detail };
static float tick[Short],tone[Rate*2],left[Frames],right[Frames];

static DSP* lane(int bpm,unsigned mask){
    DSP*d=sprout_new();assert(d);
    float where[16],velocity[16];int n=0;
    for(int i=0;i<16;i++)if(mask&(1u<<i)){
        where[n]=i/16.f;velocity[n++]=.85f;
        assert(sprout_add(d,tick,tick,Short,Rate,0));
    }
    sprout_set(d,0,bpm*10);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,n,where,velocity));
    sprout_prepare(d);return d;
}

// Twenty milliseconds contains four cycles of the 200 Hz sustain and
// 48 cycles of the 2400 Hz marker. Their projections reject one another.
static double level(const float*x,int period){
    double a=0,b=0;
    for(int i=0;i<960;i++){
        double phase=6.283185307179586*i/period;
        a+=x[i]*cos(phase);b+=x[i]*sin(phase);
    }
    return hypot(a,b)/480;
}
static void check(int bpm,unsigned a,unsigned b,int bank){
    DSP*d=lane(bpm,a),*other=b?lane(bpm,b):NULL;
    if(other)sprout_pair(d,other);
    sprout_material_style(d,1);sprout_material_mix(d,100,1);
    assert(sprout_material(d,tick,Short,Rate,1));
    if(bank==Detail)sprout_dub_target(d,1);
    assert(sprout_material(d,tone,2*Rate,Rate,2));
    if(bank==Main)sprout_dub_target(d,1);
    if(bank!=Together)assert(sprout_material(d,tick,Short,Rate,3));
    assert(sprout_material_count(d,LongRole)==1);
    const int step=720000/bpm,frames=16*Bars*step;
    int hits=0,overlap=0,longs[Bars]={0};
    sprout_reset(d);
    assert(!sprout_material_holding(d));
    for(int i=0;i<16*Bars;i++){
        int start=i*step,hit=((a|b)>>(i%16))&1;
        // Hits belong to real attacks only, never to an intervening rest.
        sprout_run(d,96,left+start,right+start);
        hits+=hit;
        assert(sprout_material_hits(d)==hits);
        int held=sprout_material_holding(d);
        sprout_run(d,step-96,left+start+96,right+start+96);
        assert(sprout_material_hits(d)==hits);
        if(!hit)continue;
        if(sprout_material_last(d)==LongRole){
            assert(held);
            longs[i/16]++;
            assert(level(left+start+2600,240)>.02);
        }else{
            assert(level(left+start+480,20)>.02);
            if(level(left+start+480,240)>.02){assert(held);overlap++;}
        }
    }
    for(int j=0;j<Bars;j++){
        assert(longs[j]<=1);
        if(j)assert(longs[j]+longs[j-1]==1);
    }
    if((a|b)==0xffff)assert(overlap>0);
    // Replay the same locked phrase, now crossing onset boundaries.
    sprout_reset(d);
    float x[503],y[503];
    for(int f=0;f<frames;f+=503){
        int n=frames-f<503?frames-f:503;
        sprout_run(d,n,x,y);
        assert(!memcmp(x,left+f,n*sizeof(float)) && !memcmp(y,right+f,n*sizeof(float)));
    }
    if(other){sprout_pair(d,NULL);sprout_free(other);}
    sprout_free(d);
}
// An interleaved loop can be loud enough to make the downbeat the
// only strong hit in each bar. The main bank must still get a turn.
static void unequal(void){
    enum {Step=6000};
    DSP*a=lane(120,0x5555),*b=sprout_new();assert(b);
    sprout_set(b,0,1200);sprout_set(b,1,100);sprout_set(b,5,100);
    sprout_set(b,6,1);sprout_set(b,11,0);sprout_set(b,12,16);sprout_set(b,31,16);
    for(int i=0;i<16;i++){
        float wave[Step]={0};
        if(i&1)for(int j=0;j<Short;j++)wave[320+j]=tick[j]*.85f;
        assert(sprout_add(b,wave,wave,Step,Rate,0));
    }
    sprout_prepare(b);sprout_pair(a,b);
    sprout_material_style(a,1);sprout_material_mix(a,100,1);
    assert(sprout_material(a,tick,Short,Rate,1));
    assert(sprout_material(a,tone,2*Rate,Rate,2));
    sprout_dub_target(a,1);
    assert(sprout_material(a,tick,Short,Rate,3));
    sprout_reset(a);
    int heard=0;
    for(int i=0;i<16*Bars;i++){
        for(int f=0;f<Step;f+=239)
            sprout_run(a,Step-f<239?Step-f:239,left+f,right+f);
        assert(sprout_material_hits(a)==i+1);
        if(sprout_material_last(a)==LongRole && level(left+2600,240)>.02)heard++;
    }
    assert(heard==Bars/2);
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
}
// A short whistle can finish in less than a beat at slow tempos. Even
// without short candidates the same recording should not start again
// immediately. With short candidates, keep playing the accepted strokes.
static void spacing(int style,int odd,int density,int shorts){
    enum { Step=6000 };
    DSP*d=lane(120,0xffff);
    int bar=odd?14:16;
    if(odd)sprout_meter(d,(1<<24)|(7<<8)|21,0);
    sprout_material_style(d,style);sprout_material_mix(d,100,1);
    sprout_material_density(d,density);
    assert(sprout_material(d,tone,Rate/2,Rate,1));
    if(shorts)assert(sprout_material(d,tick,Short,Rate,2));
    sprout_reset(d);
    int count=0,hits=0,last=-1000;
    for(int i=0;i<bar*8;i++){
        sprout_run(d,Step,left,right);
        // In 7/8 some of the original 16 attacks fall late inside a
        // cell. Inspect the following cell, still inside the whistle.
        if(last==i-1)assert(level(left+2600,240)>.02);
        int total=sprout_material_hits(d);
        if(total==hits)continue;
        assert(total==hits+1);hits=total;
        if(sprout_material_last(d)!=LongRole)continue;
        assert(i-last>=bar*2 && (density==100 || i-last>bar*2));
        last=i;count++;
    }
    assert(count>=2 && count<=4);
    if(!shorts)assert(hits==count);
    if(shorts && !odd && style==0 && density==100)assert(hits==bar*8);
    sprout_free(d);
}

// Both sounds belong to the same recording pass. There are enough
// intervening short hits to erase them from ordinary last-hit memory.
// Recognize the selected sample from audio, including across bar lines.
static void rotate(int style){
    enum { Step=6000 };
    DSP*d=lane(120,0x1111);
    sprout_material_style(d,style);sprout_material_mix(d,100,1);
    for(int i=0;i<Rate;i++)left[i]=.32f*sinf(6.2831853f*(i%40)/40.f);
    assert(sprout_material(d,tone,Rate,Rate,1));
    assert(sprout_material(d,left,Rate,Rate,1));
    assert(sprout_material_count(d,LongRole)==2);
    assert(sprout_material(d,tick,Short,Rate,2));
    sprout_reset(d);
    int total=0,held=0,previous=-1,last=-1000;
    for(int i=0;i<16*10;i++){
        sprout_run(d,Step,left,right);
        if(sprout_material_hits(d)==total)continue;
        total=sprout_material_hits(d);
        if(sprout_material_last(d)!=LongRole)continue;
        int low=level(left+2600,240)>.02,high=level(left+2600,40)>.02;
        assert(low+high==1 && previous!=low && i-last>=22);
        previous=low;last=i;held++;
    }
    assert(held>=3 && held<=8 && total>held);
    sprout_free(d);
}
int main(void){
    for(int i=0;i<Short;i++)tick[i]=.32f*sinf(6.2831853f*(i%20)/20.f);
    for(int i=0;i<2*Rate;i++)tone[i]=.32f*sinf(6.2831853f*(i%240)/240.f);
    for(int style=0;style<=2;style++){
        spacing(style,0,100,0);spacing(style,0,100,1);
        spacing(style,1,45,0);rotate(style);
    }
    puts("PASS: long cooldown and recorded timbre rotation, 4/4 and 7/8, all three modes");
    unequal();
    check(120,0xffff,0,Together);
    check(120,0x1111,0,Detail);
    check(90,0x5555,0,Main);
    check(180,0xffff,0,Detail);
    check(120,0x5555,0xaaaa,Main);
    check(120,0x1111,0x4444,Detail);
    puts("PASS: audible sustained and short voices, dense and interleaved attacks, both banks, locked block invariance");
    return 0;
}
