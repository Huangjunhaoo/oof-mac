// Offline stereo and attack probes. No device or external audio required.
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include "Stretch.h"

enum { frames=6000 };
static float l[frames],r[frames];

// Quadrature stereo gives a known envelope at every sample. A one-channel
// RMS measurement alone would miss very short destructive crossfades.
static double tone(int span,int hz,int tau){
    for(int i=0;i<frames;i++){
        double angle=6.283185307179586*hz*i/48000.;
        double env=tau?exp(-i/(double)tau):1;
        l[i]=env*cos(angle);r[i]=env*sin(angle);
    }
    AttackMap map=analyze_attacks(l,r,frames,1);
    Warp w={.adaptive=&map};
    warp_begin(&w,frames,span,1,&map);
    assert(w.active && !map.n && map.body[0].period>0);
    double floor=1,bounce=1,error=0;
    for(int i=0;i<span;i++){
        float a=0,b=0;
        warp_read(&w,l,r,frames,span,i,0,1,&a,&b);
        assert(isfinite(a) && isfinite(b));
        if(i<600){assert(a==l[i] && b==r[i]);}
        if(i>=span-256){assert(a==l[i+frames-span] && b==r[i+frames-span]);}
        double mag=hypot(a,b);
        floor=fmin(floor,mag);
        bounce=fmax(bounce,mag/floor);
        error+=(mag-1)*(mag-1);
    }
    assert(fabs(w.pos-frames)<1.e-6);
    if(!tau){
        assert(floor>.985 && sqrt(error/span)<.006);
        return sqrt(error/span);
    }
    assert(w.decay>0);
    double rise=20*log10(bounce);
    assert(rise<.5);
    return rise;
}

static void drums(int span){
    // Two sharp onsets with diffuse, falling noise tails. No new impulse
    // may appear inside either tail when the reader jumps backwards.
    const int split=2976;
    uint32_t seed=31415;
    for(int i=0;i<frames;i++){
        int age=i<split?i:i-split;
        seed=seed*1664525u+1013904223u;
        float noise=((int)(seed>>16)-32768)/32768.f;
        l[i]=age==0?1.f:.13f*noise*expf(-age/900.f);
        r[i]=-.5f*l[i];
    }
    AttackMap map=analyze_attacks(l,r,frames,1);
    assert(map.n==1 && !map.body[0].period && !map.body[1].period);
    Warp w={.adaptive=&map};
    warp_begin(&w,frames,span,1,&map);
    int hits=0;
    for(int i=0;i<span;i++){
        float a=0,b=0;
        warp_read(&w,l,r,frames,span,i,0,1,&a,&b);
        assert(isfinite(a) && b==-.5f*a);
        if(fabsf(a)>.5f){
            assert(a==1 && (i==0 || abs(i-split*span/frames)<=48));
            hits++;
        }
        int j=w.region,age=i-w.dest[j];
        if(age<480)assert(a==l[w.source[j]+age]);
    }
    assert(hits==2 && w.pos==frames);
}

int main(void){
    const int freq[]={44,60,80,92,103,145,234,300,400,632,982,2000};
    double rms=0,rise=0;
    for(int span=frames/2;span<=frames*2;span*=4){
        for(int i=0;i<12;i++)rms=fmax(rms,tone(span,freq[i],0));
        for(int i=0;i<3;i++)for(int tau=1200;tau<=4800;tau*=2)
            rise=fmax(rise,tone(span,freq[i*3],tau));
        drums(span);
    }
    printf("PASS: half/double, 24 stereo tones (worst RMS %.3f%%), 18 decays (max rebound %.2f dB), two intact attacks\n",100*rms,rise);
}
