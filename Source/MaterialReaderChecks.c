#include "Sprout.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>
#include <limits.h>
#include <stdio.h>
#define SR 48000
#include "PhraseTypes.h"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
// This header defines the public default getter as well as the ramp type.
// Keep this private reader fixture linkable with the regular engine tests.
#define sprout_fx_default reader_check_fx_default
#include "FXBus.h"
#undef sprout_fx_default
#include "Live.h"
#pragma clang diagnostic pop
static double rnd(uint32_t s,int lane){
    uint32_t a=s+lane*0x9e3779b9u;
    a ^= a >> 16;a*=0x7feb352d;a ^= a >> 15;a*=0x846ca68b;a ^= a >> 16;
    return a*(1./4294967296.);
}

enum { Beat=6000, MaxFrames=LiveSamples*2 };
static DubState bank;
static float sourceData[LiveSamples];
static LiveSlot source={.data=sourceData,.capacity=LiveSamples};
static float mid[MaxFrames],spread[MaxFrames],original[LiveSamples];
static void ramp(int n){
    source.length=n;
    for(int j=0;j<n;j++)source.data[j]=original[j]=.24f+.6f*j/n;
    // A read beyond the actual clip should fail even inside the PCM buffer.
    for(int j=n;j<LiveSamples;j++)source.data[j]=NAN;
}
static int start(int fx,int amount,int copies,unsigned seed,float step){
    DubSlot*s=&bank.slots[0];
    assert(!bank.count && !s->readers);
    s->clip=&source;s->material=1;s->gain=1;s->readers=1;
    bank.material.wet=1;bank.gain[0].value=1;
    DubReader*r=bank.voice;
    *r=(DubReader){.slot=s,.remaining=source.length,.velocity=1};
    material_fx_begin(r,amount,seed,step,fx,copies);
    bank.count=1;
    assert(r->remaining>=1 && r->remaining<=MaxFrames);
    return r->remaining;
}
static int render(int fx,int amount,int copies,unsigned seed,float step){
    int n=start(fx,amount,copies,seed,step);
    float lastL=0,lastR=0;
    for(int i=0;i<n;i++){
        mid[i]=dub_next(&bank,&spread[i]);
        float l=mid[i]+spread[i],r=mid[i]-spread[i];
        assert(isfinite(l) && isfinite(r) && fabsf(l)<=.841f && fabsf(r)<=.841f);
        assert(fx==FxGrain || !spread[i]);
        if(amount>0 && fx>=0 && fx<FxCount && source.length>=576){
            assert(fabsf(l-lastL)<.04f && fabsf(r-lastR)<.04f);
            assert((i && i!=n-1) || (l==0 && r==0));
        }
        lastL=l;lastR=r;
    }
    assert(!bank.count && !bank.slots[0].readers);
    assert(!memcmp(source.data,original,source.length*sizeof(float)));
    return n;
}
// A linear ramp exposes true read direction and instantaneous pitch.
static float speed(int i){return (mid[i+40]-mid[i-40])*source.length/(.6f*80);}
static void gestures(void){
    ramp(12000);
    render(FxLift,100,4,123,Beat);assert(speed(1500)>speed(250)+.1f);
    render(FxGlide,100,4,123,Beat);assert(fabsf(speed(5000)-speed(500))>.1f);
    render(FxReverse,100,4,123,Beat);assert(fabsf(speed(1500)+1)<.001f);
    render(FxBrake,100,4,123,Beat);
    assert(speed(128)>.95f && speed(3600)<.45f && mid[Beat-96]<.05f);
    int n=render(FxCatch,100,4,123,Beat);
    assert(n<Beat && (n&1) && speed(800)>.999f && speed(n-800)<-.999f);
    for(int i=100;i<=n/2;i++)assert(mid[i]==source.data[i] && mid[i]==mid[n-1-i]);
    n=render(FxHalf,100,4,123,Beat);
    assert(n==2*source.length-1 && fabsf(speed(12000)-.5f)<.001f);
    for(int mode=0;mode<3;mode++){
        int fx=mode==0?FxRoll:mode==1?FxRatchet:FxStair;
        n=render(fx,100,6,123,Beat);
        assert(n==Beat);
        int count=0,previous=0,period=Beat;
        float initial=0,prior=0;
        for(int i=0;i<n;i++)if(!i || (!mid[i-1] && !mid[i])){
            if(count>0)assert(fx==FxRatchet?i-previous<period:i-previous==Beat/6);
            // Normalise by the decay between sub-attacks.
            if(fx==FxStair){
                float rate=speed(i+180)*(1.f+.13f*count);
                if(!count)initial=rate;
                else if(count>1)assert((rate-prior)*(prior-initial)>0);
                if(count==5)assert(fabsf(rate-.5f)<.002f || fabsf(rate-2.f)<.002f);
                prior=rate;
            }
            if(count)period=i-previous;
            previous=i;count++;
        }
        assert(count==6 && (fx!=FxRatchet || n-previous<period));
    }
    n=render(FxGrain,100,4,123,Beat);
    float held[Beat],pan[Beat],lo=0,hi=0;
    assert(n==Beat);
    for(int i=0;i<Beat;i++){
        held[i]=mid[i];pan[i]=spread[i];
        lo=fminf(lo,spread[i]);hi=fmaxf(hi,spread[i]);
        assert(mid[i]<.23f); // reading the head, never scanning the whole source
    }
    assert(lo<-.06f && hi>.06f);
    render(FxGrain,100,4,123,Beat);
    assert(!memcmp(mid,held,sizeof held) && !memcmp(spread,pan,sizeof pan));
    render(FxGrain,100,4,124,Beat);
    assert(memcmp(mid,held,sizeof held));
}
static void boundaries(void){
    int lengths[]={16,64,576,577,2333,16003,LiveSamples};
    float steps[]={NAN,-3,2400,5133.312f,18000,INFINITY};
    int levels[]={INT_MIN,0,1,25,65,100,INT_MAX};
    int counts[]={INT_MIN,-1,1,2,3,4,6,INT_MAX};
    for(int i=0;i<7;i++){
        ramp(lengths[i]);
        for(int f=0;f<FxCount;f++)for(int k=0;k<6;k++)for(int j=0;j<7;j++){
            int n=render(f,levels[j],counts[(i+k+j)%8],733u*i+k,steps[k]);
            if(levels[j]<=0)assert(n==source.length && !memcmp(mid,source.data,n*sizeof(float)));
        }
    }
    ramp(576);
    for(int f=0;f<FxCount;f++){
        start(f,100,6,706,Beat);
        float side;
        for(int i=0;i<Beat/6-60 && bank.count;i++)dub_next(&bank,&side);
        if(!bank.count)continue;
        DubReader*r=bank.voice;
        r->release=1;if(r->remaining>192)r->remaining=192;
        for(int i=0;bank.count;i++){
            assert(i<192);
            float y=dub_next(&bank,&side);
            if(i>=60 && (f==FxRoll || f==FxStair))assert(y==0);
        }
        assert(!bank.slots[0].readers);
    }
}
int main(void){
    gestures();boundaries();
    puts("PASS: ten Quick Cook readers, exact reverse catch, braking, shrinking ratchets, stereo grains, octave steps, short clips and release");
}
