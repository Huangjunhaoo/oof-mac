// Calibration pulses on separate channels identify all performed and added
// notes without trusting the internal cue counters. No playback device.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
enum { Tick=6000,Bar=16*Tick,Len=720 };
static float l[Bar],r[Bar],oldL[Bar],oldR[Bar],mark[Len],zero[Len],back[Len];
static DSP* lane(unsigned accents,int delay){
    DSP*d=sprout_new();assert(d);
    for(int i=0;i<16;i++){
        float a[Tick]={0};
        if(accents&(1u<<i))for(int j=0;j<Len;j++)a[delay+j]=mark[j];
        assert(sprout_add(d,a,a,Tick,48000,0));
    }
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);sprout_track_gain(d,100);
    sprout_material_mix(d,100,0);sprout_set(d,FXDrum,100);
    return d;
}
static void score(DSP*d,int dense){
    Unison*u=sprout_unison_new(1);assert(u);
    assert(!sprout_unison_color(u,2,mark,zero,Len,48000,.3f,.8f));
    assert(sprout_unison_color(u,0,zero,mark,Len,48000,.3f,.8f));
    assert(sprout_unison_color(u,1,zero,back,Len,48000,.2f,.9f));
    // Left channel = original, right channel = responses, with A and B
    // marked by opposite polarity. Opening eighth rest in the sparse take.
    for(int i=0;i<(dense?24:2);i++){
        double pos=dense?i/24.:(i?10.:2.)/16.;
        assert(sprout_unison_event(u,round(pos*16)/16));
        assert(sprout_unison_timing(u,pos));
        assert(sprout_unison_part(u,0,mark,zero,Len,48000,1));
    }
    sprout_unison_publish(d,u);sprout_unison_mode(d,0);
}
static unsigned play(DSP*d,int follow,int block,int reset,int dense){
    sprout_unison_follow(d,follow);if(reset)sprout_reset(d);
    for(int i=0;i<Bar;i+=block)sprout_run(d,Bar-i<block?Bar-i:block,l+i,r+i);
    unsigned mask=0;
    for(int i=0;i<Bar;i++){
        assert(isfinite(l[i]) && isfinite(r[i]));
        if(r[i]!=0)mask|=1u<<(i/Tick);
        if(!dense && i<2*Tick)assert(!l[i] && !r[i]);
    }
    if(dense){
        for(int i=0;i<24;i++)assert(l[4000*i+48]>.1f);
        assert(!mask);
    }else{
        assert(l[2*Tick+48]>.1f && l[10*Tick+48]>.1f);
        assert(!(mask&0x404));
        if(follow==100){assert(!mask);memcpy(oldL,l,sizeof l);}
        else assert(!memcmp(oldL,l,sizeof l));
    }
    return mask;
}
static void test(void){
    DSP*d=lane(0x1111,0),*b=lane(0x4040,480);
    sprout_pair(d,b);score(d,0);
    for(int route=1;route<=3;route++){
        sprout_set(d,RouteUnison,route);
        play(d,100,97,1,0);
        unsigned m=play(d,60,113,1,0);
        unsigned expected=route==1?0x1110:route==2?0x4040:0x5150;
        printf("route %d accents %04x\n",route,m);
        assert(m && !(m&~expected));
        for(int i=0;i<16;i++)if(m&(1u<<i)){
            if(0x4040&(1u<<i))assert(r[i*Tick+48]<-.05);
            else assert(r[i*Tick+48]>.05);
        }
        memcpy(oldR,r,sizeof r);
        sprout_track_gain(d,0);sprout_track_gain(b,0);
        assert(play(d,60,397,1,0)==m && !memcmp(oldR,r,sizeof r));
        sprout_track_gain(d,100);sprout_track_gain(b,100);
    }
    sprout_set(d,RouteUnison,RouteBoth);
    int last=-1;
    for(int n=0;n<=4;n++){
        int amount=100-25*n;
        unsigned m=play(d,amount,81,1,0);
        printf("follow %d%%, added %d mask %04x\n",amount,__builtin_popcount(m),m);
        assert(__builtin_popcount(m)>=last);last=__builtin_popcount(m);
        if(!amount)assert(m&~0x5150);
    }
    memcpy(oldR,r,sizeof r);play(d,0,149,0,0);assert(!memcmp(oldR,r,sizeof r));
    sprout_set(d,6,0);int changed=0;
    for(int i=0;i<6;i++){play(d,0,273,0,0);changed+=memcmp(oldR,r,sizeof r)!=0;}
    assert(changed>0);
    play(d,100,223,0,0);
    sprout_set(d,1,0);sprout_set(b,1,0);
    assert(!play(d,0,181,1,0));
    sprout_set(d,1,100);sprout_set(b,1,100);
    score(d,1);play(d,0,333,1,1);play(d,100,159,1,1);
    sprout_pair(d,NULL);sprout_free(b);sprout_free(d);
    puts("PASS: real A/B accents, late accent snapped to grid, independent faders, responses, Q, dense triplets and clean rests");
}
static void reply_interval(void){
    DSP*d=lane(1,0);
    Unison*u=sprout_unison_new(1);
    assert(sprout_unison_color(u,0,zero,mark,Len,48000,.5f,.7f));
    for(int j=0;j<2;j++){
        assert(sprout_unison_event(u,j/16.));
        assert(sprout_unison_timing(u,j/12.));
        assert(sprout_unison_part(u,0,mark,zero,Len,48000,1));
    }
    sprout_unison_publish(d,u);sprout_unison_mode(d,0);
    sprout_unison_follow(d,0);sprout_reset(d);sprout_run(d,Bar,l,r);
    assert(l[48]>.1f && l[8048]>.1f && sprout_unison_hits(d)==2);
    for(int i=0;i<16000;i++)assert(!r[i]);
    assert(r[16048]>.04f);
    sprout_unison_follow(d,100);sprout_run(d,Bar,l,r);
    for(int i=0;i<Bar;i++)assert(!r[i]);
    assert(l[48]>.1f && l[8048]>.1f && sprout_unison_hits(d)==4);
    sprout_free(d);
    puts("PASS: answer completes a performed triplet exactly once, 100% removes only the answer");
}
static void dynamics(void){
    DSP*d=lane(0xffff,0);
    float accents[2]={0};
    int counts[2]={0};
    for(int ghost=0;ghost<=1;ghost++){
        Unison*u=sprout_unison_new(1);assert(u);
        assert(sprout_unison_color(u,0,zero,mark,Len,48000,.4f,.8f));
        for(int j=0;j<2;j++){
            double pos=(j?10.:2.)/16.;
            assert(sprout_unison_event(u,pos));assert(sprout_unison_timing(u,pos));
            assert(sprout_unison_part(u,0,mark,zero,Len,48000,ghost?.25f:1.f));
        }
        sprout_unison_publish(d,u);sprout_unison_mode(d,0);
        sprout_unison_follow(d,0);sprout_reset(d);sprout_run(d,Bar,l,r);
        assert(sprout_unison_hits(d)==2);
        for(int j=0;j<16;j++){
            float power=fabsf(r[j*Tick+48]);
            if(power>0)counts[ghost]++;
            accents[ghost]=fmaxf(accents[ghost],power);
            if(ghost && (j==3 || j==11))assert(power==0);
        }
        memcpy(oldL,l,sizeof l);
        sprout_unison_follow(d,100);sprout_reset(d);sprout_run(d,Bar,l,r);
        assert(!memcmp(oldL,l,sizeof l));
        for(int i=0;i<Bar;i++)assert(!r[i]);
    }
    printf("Answer strong %.3f quiet %.3f count %d/%d\n",accents[0],accents[1],counts[0],counts[1]);
    assert(accents[0]>1.6f*accents[1] && accents[1]>.01f && counts[0]>=counts[1]);
    sprout_free(d);
    puts("PASS: quiet endings leave space and quieter fills; full follow preserves exactly the performed strokes");
}
int main(void){
    setbuf(stdout,NULL);
    for(int j=0;j<Len;j++){
        mark[j]=.35f*cosf(.022f*j)*expf(-j/360.f);back[j]=-mark[j];
    }
    test();reply_interval();dynamics();
}
