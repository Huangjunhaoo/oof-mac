// Offline probe: a decaying drum crosses the grid line. An independent
// spike on R marks the attack we want density to omit.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { step=6000, total=step*16 };
static float l[total],r[total],a[total],b[total];
static DSP* source(int spike){
    DSP*d=sprout_new();assert(d);
    for(int j=0;j<total;j++){
        int k=j%(step*4);
        float y=.38f*cos(6.283185307179586*k/480.)*exp(-k/9500.);
        l[j]=y;r[j]=k==step+spike?.69f:y*.5f;
    }
    for(int i=0;i<16;i++)assert(sprout_add(d,l+i*step,r+i*step,step,48000,0));
    sprout_set(d,0,1200);sprout_set(d,1,1);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,8,731);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);sprout_reset(d);
    return d;
}
static void render(DSP*d,int length,int block){
    for(int at=0;at<length;at+=block){
        int n=length-at<block?length-at:block;
        sprout_run(d,n,a+at,b+at);
    }
}
static double rms(int start,int count){
    double energy=0;
    for(int i=start;i<start+count;i++)energy+=a[i]*a[i];
    return sqrt(energy/count);
}
static void probe(int spike,int bpm,int pitch,int human){
    DSP*d=source(spike);
    int span=720000/bpm;
    sprout_set(d,0,bpm*10);sprout_set(d,39,pitch);sprout_set(d,4,human);
    sprout_reset(d);render(d,span*2,127);
    assert(sprout_get(d,10)==-1);
    for(int i=0;i<2*span;i++){
        assert(isfinite(a[i]) && fabsf(b[i]-.5f*a[i])<.000002f);
        if(i>=span+span*3/4)assert(a[i]==0);
    }
    if(!spike){
        assert(a[span]==0 && fabsf(a[span-1])<.00001f);
        assert(rms(span-96,96)<.01);
    }else if(!pitch){
        assert(rms(span+576,480)>.01);
        assert(rms(span+spike,128)==0);
    }
    // No device callback boundary may change either the plan or the fade.
    float ref[36000];assert(span*2<=36000);
    memcpy(ref,a,span*2*sizeof(float));
    sprout_reset(d);render(d,span*2,509);
    assert(!memcmp(ref,a,span*2*sizeof(float)));
    sprout_free(d);
}
int main(void){
    for(int pitch=-60;pitch<=60;pitch+=60)for(int bpm=80;bpm<=240;bpm+=40){
        probe(1920,bpm,pitch,0);
        probe(0,bpm,pitch,100);
    }
    DSP*d=source(0);
    sprout_set(d,1,100);sprout_reset(d);render(d,total,151);
    assert(!memcmp(a,l,sizeof a) && !memcmp(b,r,sizeof b));
    sprout_set(d,1,0);sprout_reset(d);render(d,total,256);
    for(int i=0;i<total;i++)assert(a[i]==0 && b[i]==0);
    sprout_set(d,13,1);sprout_reset(d);render(d,total,257);
    assert(!memcmp(a,l,sizeof a) && !memcmp(b,r,sizeof b));
    sprout_set(d,13,0);sprout_set(d,1,100);sprout_reset(d);
    render(d,step,187);
    sprout_set(d,1,1);
    float last=a[step-1];
    render(d,step,83);
    assert(sprout_get(d,10)==-1 && a[0]==last && rms(96,step-96)==0);
    sprout_free(d);
    puts("PASS: density decay, no late attack leakage, tempo / pitch / live edit, bypass and mute");
}
