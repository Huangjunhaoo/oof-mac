#pragma once
#include "Timbre.h"

// Soft traits of one 48 kHz mono slice. Computed once, before publication.
// One vowel can be both sustained and pitched. Nothing changes the source
// samples, existing sound roles or grid, even at high variation settings.
typedef struct {float burst,sustain,bass,noise,tonal;} MaterialCharacter;

static inline float character_ramp(float x){
    x=fminf(1.f,fmaxf(0.f,x));
    return x*x*(3.f-2.f*x);
}

// Compare a 40 ms window around the centre of energy with itself. Use only
// peaks after the initial zero crossing. A slow envelope is not a pitch.
// A deep negative trough distinguishes a simple pitched sound from a
// sustained vowel with several strong harmonics.
static float character_period(const float*x,int n,int centre,float*purity){
    enum { Points=480 };
    float a[Points];
    int len=n/4;
    if(len>Points)len=Points;
    int start=centre-2*len;
    if(start<0)start=0;
    if(start+4*len>n)start=n-4*len;
    float mean=0;
    for(int i=0;i<len;i++){
        const float*t=x+start+4*i;
        a[i]=t[0]+t[1]+t[2]+t[3];mean+=a[i];
    }
    mean/=len;
    float energy=0;
    for(int i=0;i<len;i++){a[i]-=mean;energy+=a[i]*a[i];}
    float left=energy,right=energy,peak=0,trough=0;
    for(int lag=1;lag<=len/2;lag++){
        left-=a[len-lag]*a[len-lag];right-=a[lag-1]*a[lag-1];
        float xy=0;
        for(int i=0;i<len-lag;i++)xy+=a[i]*a[i+lag];
        float corr=2.f*xy/fmaxf(1.e-12f,left+right);
        trough=fminf(trough,corr);
        if(lag>=6 && trough<0)peak=fmaxf(peak,corr);
    }
    *purity=character_ramp((-trough-.64f)/.33f);
    return character_ramp((peak-.37f)/.54f);
}

static MaterialCharacter material_character(const float*x,int n){
    MaterialCharacter c={0};
    if(!x || n<16)return c;
    // 5 ms energy blocks measure the occupied time even if the detector
    // left silence around a short attack. Effective duration is invariant
    // to gain, polarity and the length of a zero-padded tail.
    TimbreSplit bass=timbre_split(145,48000),air=timbre_split(1850,48000);
    TimbreState a={0},b={0};
    double sum=0,total=0,squares=0,moment=0,low=0,high=0;
    for(int start=0;start<n;start+=240){
        int end=start+240<n?start+240:n;
        double e=0;
        for(int i=start;i<end;i++){
            double v=x[i],lo,mid;
            double up=timbre_high(&a,bass,v,&lo);
            double hi=timbre_high(&b,air,up,&mid);
            sum+=v;e+=v*v;low+=lo*lo;high+=hi*hi;
        }
        total+=e;squares+=e*e;moment+=.5*(start+end)*e;
    }
    if(!(total>1.e-12) || !isfinite(total) || sum*sum>.92*n*total)return c;
    float ms=(float)(5*total*total/squares);
    c.burst=1-character_ramp((ms-24.f)/83.f);
    c.bass=character_ramp(((float)(low/total)-.14f)/.64f);
    float pure=0;
    float period=character_period(x,n,(int)(moment/total),&pure);
    float bright=character_ramp(((float)(high/total)-.015f)/.25f);
    c.noise=bright*(1-period)*(1-.68f*c.burst);
    c.tonal=period*(.54f+.46f*pure)*character_ramp((ms-14.f)/45.f);
    c.sustain=character_ramp((ms-53.f)/110.f)*(1-.75f*c.bass)
              *(1-.94f*c.noise)*(1-.58f*pure);
    return c;
}
