#include "Timbre.h"
#include <assert.h>
#include <stdio.h>

// Single decaying test pulses, with independently pitched channels.
static Timbre pulse(int sr,double left,double right,double decay,double delay,float gain,int polarity){
    float l[9600],r[9600];
    int n=sr/10;
    assert(n<=9600);
    for(int i=0;i<n;i++){
        double t=i/(double)sr-delay;
        double env=t<0?0:gain*exp(-decay*t)*(1-exp(-2500*t));
        l[i]=(float)(env*sin(6.283185307179586*left*t));
        r[i]=(float)(polarity*env*sin(6.283185307179586*right*t));
    }
    return timbre_measure(l,r,n,sr/48000.);
}
int main(void){
    Timbre bass=pulse(48000,70,70,18,0,.5f,1);
    Timbre body=pulse(48000,770,770,66,0,.5f,1);
    Timbre hat=pulse(48000,7000,7000,46,0,.5f,1);
    assert(bass.low>.9f && body.low+body.high<.1f && hat.high>.9f);
    float lowMid=timbre_distance(bass,body),midHigh=timbre_distance(body,hat);
    assert(lowMid>.6f && midHigh>.6f && timbre_distance(bass,hat)>.65f);
    assert(lowMid==timbre_distance(body,bass) && timbre_distance(bass,bass)==0);
    assert(timbre_distance(bass,pulse(48000,88,88,18,0,.15f,1))<.08f);
    assert(timbre_distance(body,pulse(44100,770,770,66,0,.5f,-1))<.02f);
    assert(timbre_distance(hat,pulse(96000,7000,7000,46,0,.5f,0))<.04f);
    Timbre mixed=pulse(48000,70,7000,18,0,.5f,1);
    assert(mixed.low>.43f && mixed.high>.43f);
    assert(timbre_distance(mixed,pulse(48000,7000,70,18,0,.5f,-1))<.0001f);
    assert(timbre_distance(body,pulse(48000,770,770,0,0,.5f,1))>.14f);
    assert(timbre_distance(body,pulse(48000,770,770,66,.060,.5f,1))>.10f);
    assert(timbre_distance(bass,pulse(48000,7000,7000,46,0,.0001f,1))<.01f);
    float shortClip[16]={1};
    assert(timbre_measure(shortClip,shortClip,16,1).confidence<.02f);
    assert(timbre_distance(hat,pulse(48000,0,0,0,0,0,1))==0);
    printf("PASS: timbre bass/body %.3f, body/bright %.3f, stereo mixtures, envelope, 44.1/48/96 kHz and low-confidence slices\n",lowMid,midHigh);
}
