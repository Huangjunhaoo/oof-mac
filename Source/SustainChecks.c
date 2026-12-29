// Exercise the public, pre-resampling classifier with deterministic signals.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static float samples[3*96000];
static void check(DSP*d,int rate,int n,int expected,const char*name){
    sprout_dub_clear(d);
    assert(sprout_material(d,samples,n,rate,1));
    int held=sprout_material_count(d,3);
    if(held!=expected)fprintf(stderr,"%s at %d Hz: got %d, expected %d\n",name,rate,held,expected);
    assert(held==expected);
}

int main(void){
    DSP*d=sprout_new();assert(d);
    const int rates[]={8000,22050,44100,48000,96000};
    const double tau=6.283185307179586;
    unsigned seed=91;
    for(int k=0;k<5;k++){
        int rate=rates[k];
        for(int i=0;i<3*rate;i++){
            double t=(double)i/rate;
            samples[i]=.24*sin(tau*183*t+.75*sin(tau*5*t))*(1+.70*cos(tau*4.5*t));
        }
        check(d,rate,rate*37/100,0,"short");
        check(d,rate,rate*40/100,1,"threshold");
        check(d,rate,3*rate,1,"held tremolo");
        for(int i=rate/4;i<rate*28/100;i++)samples[i]=0;
        samples[rate/2]=NAN;
        check(d,rate,rate,1,"brief breath");
        for(int i=0;i<rate;i++)samples[i]=.5*exp(-4.*i/rate)*sin(tau*96*i/rate);
        check(d,rate,rate,0,"falling drum tail");
        for(int i=0;i<rate;i++)samples[i]=(i%(rate/6)<rate/10)?.3*sin(tau*455*i/rate):0;
        check(d,rate,rate,0,"separate attacks");
        for(int i=0;i<rate;i++){
            seed=1664525u*seed+1013904223u;
            samples[i]=.015f*((seed>>8)/8388608.f-1);
        }
        check(d,rate,rate,1,"sustained noise");
        for(int i=0;i<rate/12;i++)samples[i]+=.45*sin(tau*250*i/rate);
        check(d,rate,rate,0,"hit over a noise floor");
        for(int i=0;i<rate;i++)samples[i]=i<rate/100?.5*sin(tau*1700*i/rate):.05*sin(tau*155*i/rate);
        check(d,rate,rate,1,"vowel after a plosive");
        for(int i=0;i<rate;i++)samples[i]*=-.03f;
        check(d,rate,rate,1,"soft inverted vowel");
        // Same 40 ms consonant and comparable tail levels, varying only
        // stability, length and periodicity after the attack.
        int attack=rate/25;
        for(int i=0;i<rate;i++)samples[i]=i<attack?.48*sin(tau*850*i/rate):.07*sin(tau*200*i/rate);
        check(d,rate,rate,1,"strong consonant, quiet held vowel");
        check(d,rate,rate/2,0,"short quiet release");
        for(int i=attack;i<rate;i++)samples[i]=.07*exp(-1.25*(i-attack)/rate)*sin(tau*200*i/rate);
        check(d,rate,rate,0,"decaying pitched release");
        for(int i=attack;i<rate;i++)samples[i]=.07*sin(tau*60*i/rate);
        check(d,rate,rate,0,"mains hum after consonant");
        for(int i=attack;i<rate;i++){
            seed=1664525u*seed+1013904223u;
            samples[i]=.085f*((seed>>8)/8388608.f-1);
        }
        check(d,rate,rate,0,"steady noise after consonant");
    }
    sprout_free(d);
    puts("PASS: sustained tones and noise, dip tolerance, drum tails, repeated hits and floor rejection at 8–96 kHz");
    return 0;
}
