// One isolated hit through the real stereo D path. Null against the same
// performance with D up, so the dry transient cannot disguise a silent tap.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

enum { Ms=48, Frames=1000*Ms, Tap=20*Ms };
typedef struct {float l[Frames],r[Frames];} Audio;
static Audio dry,wet,spring,other;
static float hit[12000],rest[12000];
static const int colors[8]={66,86,82,88,88,95,88,96};

static DSP*fixture(int bpm,int dense){
    DSP*d=sprout_new();assert(d);
    int step=720000/bpm;
    unsigned seed=35;
    for(int i=0;i<720;i++){
        seed=seed*1664525u+1013904223u;
        hit[i]=expf(-i*.005f)*(.16f*(int)seed/2147483648.f+.17f*sinf(.054f*i));
    }
    assert(sprout_add(d,hit,hit,step,48000,0));
    float*next=dense?hit:rest;
    for(int i=1;i<16;i++)assert(sprout_add(d,next,next,step,48000,0));
    sprout_set(d,0,bpm*10);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);
    return d;
}
static void select_space(DSP*d,int model){
    static const int controls[][4]={
        {100,27,50,50},{94,6,12,60},{104,22,87,30},{93,5,32,53},
        {100,46,72,44},{94,17,38,66},{92,19,43,65},{99,10,40,59}
    };
    for(int i=0;i<4;i++)sprout_set(d,FXSpaceLevel+i,controls[model][i]);
    sprout_set(d,FXSpaceMode,model);assert(sprout_get(d,FXSpaceMode)==model);
    sprout_set(d,FXSpaceColorType,model); // Original 0.5.19 pairing
}
static void render(DSP*d,Audio*a,int start,int end,int block){
    for(int i=start;i<end;i+=block)sprout_run(d,end-i<block?end-i:block,a->l+i,a->r+i);
    for(int i=start;i<end;i++){
        assert(isfinite(a->l[i]) && isfinite(a->r[i]));
        assert(fabsf(a->l[i])<=.991f && fabsf(a->r[i])<=.991f);
        if(a!=&dry){a->l[i]-=dry.l[i];a->r[i]-=dry.r[i];}
    }
}
static double energy(const Audio*a,int fromMs,int toMs){
    double total=0;
    for(int i=fromMs*Ms;i<toMs*Ms;i++)total+=a->l[i]*a->l[i]+a->r[i]*a->r[i];
    return total;
}
static void reference(DSP*d){
    sprout_reset(d);render(d,&dry,0,Frames,211);
    assert(energy(&dry,0,20)>.01 && energy(&dry,100,1000)<1e-10);
}
static void tap(DSP*d,int model,int block,int change,Audio*a){
    select_space(d,model);sprout_reset(d);sprout_set(d,19,1);
    render(d,a,0,Tap,block);
    assert(sprout_get(d,17)==(model?100:0));
    sprout_set(d,19,0);
    if(change){select_space(d,0);sprout_set(d,FXSpaceColor,0);} // release a temporary number key
    render(d,a,Tap,Frames,block);
}
static int gate_end(DSP*d){
    tap(d,7,127,0,&wet);
    for(int i=Frames-1;i>=0;i--)
        if(fabsf(wet.l[i])+fabsf(wet.r[i])>1e-6f)return i/Ms;
    return 0;
}
static double difference(const Audio*a,const Audio*b,int frames){
    double sum=0;
    for(int i=0;i<frames;i++){
        float l=a->l[i]-b->l[i],r=a->r[i]-b->r[i];
        sum+=l*l+r*r;
    }
    return sum;
}
// Hold space, levels and source constant while changing only the color.
// A tap ends before any wet sample arrives. Compare the two stereo tails.
static void color_matrix(DSP*d,int model){
    enum { End=320*Ms };
    static Audio rows[8];
    double ref=energy(&wet,0,320);
    for(int type=0;type<8;type++){
        for(int pass=0;pass<3;pass++){
            int amount=pass?84:0,block=pass==2?509:113;
            Audio*a=pass==1?rows+type:&other;
            sprout_set(d,FXSpaceColor,amount);sprout_set(d,FXSpaceColorType,type);
            assert(sprout_get(d,FXSpaceMode)==model && sprout_get(d,FXSpaceColor)==amount);
            assert(sprout_get(d,FXSpaceColorType)==type);
            sprout_reset(d);sprout_set(d,19,1);render(d,a,0,Tap,block);
            sprout_set(d,19,0);render(d,a,Tap,End,block);
            if(pass==0)assert(difference(a,&wet,End)<1e-9);
            if(pass==2)assert(difference(a,rows+type,End)<1e-9);
        }
        assert(energy(rows+type,0,320)>1e-6);
        assert(difference(rows+type,&wet,End)>ref*1e-5);
        for(int prior=0;prior<type;prior++)
            assert(difference(rows+type,rows+prior,End)>ref*1e-5);
    }
    sprout_set(d,FXSpaceColor,0);
}
static void color_check(DSP*d,int m){
    // Measured D return energy relative to the dry hit on 0.5.18.
    static const double plain[8]={.0105,.2611,.2449,.2208,.1729,.2694,.2475,.2889};
    assert(fabs(energy(&wet,0,180)/energy(&dry,0,20)-plain[m])<.001);
    sprout_set(d,FXSpaceColor,colors[m]);tap(d,m,127,0,&other);
    double diff=difference(&other,&wet,Frames);
    assert(diff>.003*energy(&wet,0,1000) && energy(&other,0,1000)>.001);
    if(m==5){
        // Release before the first wet sample reaches the output.
        tap(d,m,211,1,&wet);
        for(int i=Tap;i<Frames;i++)
            assert(fabsf(wet.l[i]-other.l[i])<1e-5f && fabsf(wet.r[i]-other.r[i])<1e-5f);
    }
    select_space(d,m);sprout_set(d,FXSpaceColor,100);sprout_set(d,FXSpaceLevel,0);
    sprout_reset(d);sprout_set(d,19,1);render(d,&other,0,Frames,173);
    assert(energy(&other,0,1000)<1e-10);
    sprout_set(d,19,0);sprout_set(d,FXSpaceColor,0);
}
static void rapid_changes(void){
    DSP*d=fixture(120,1);
    sprout_reset(d);render(d,&dry,0,Frames,127);
    sprout_set(d,FXSpaceColor,150);assert(sprout_get(d,FXSpaceColor)==100);
    sprout_reset(d);sprout_set(d,19,1);
    for(int m=0;m<8;m++){
        select_space(d,m);sprout_set(d,FXSpaceLevel,150);
        render(d,&wet,m*6000,(m+1)*6000,317);
        assert(energy(&wet,m*125,(m+1)*125)>1e-5);
    }
    sprout_free(d);
}
int main(void){
    DSP*d=fixture(120,0);reference(d);
    assert(sprout_fx_default(FXSpaceMode)==0);
    assert(sprout_fx_default(FXSpaceColor)==0);
    assert(sprout_fx_default(FXSpaceColorType)==0);
    double tail[8];
    for(int m=0;m<8;m++){
        tap(d,m,127,0,&wet);
        double early=energy(&wet,0,180);
        tail[m]=energy(&wet,350,1000)/fmax(early,1e-12);
        printf("D%d: tap wet/dry %.4f, late/early %.5f\n",m+1,early/energy(&dry,0,20),tail[m]);
        assert(early>energy(&dry,0,20)*.0001);
        if(m==5)spring=wet;
        color_matrix(d,m);
        color_check(d,m);
    }
    puts("PASS: 8 spaces x 8 distinct colors, 0% null, 20 ms tap and 113/509-frame blocks");
    assert(tail[2]>tail[1]*3 && tail[4]>tail[3]*3);
    tap(d,5,509,0,&other);
    for(int i=0;i<Frames;i++){
        assert(fabsf(spring.l[i]-other.l[i])<1e-5f && fabsf(spring.r[i]-other.r[i])<1e-5f);
    }
    tap(d,5,211,1,&other);
    assert(energy(&other,180,500)>energy(&spring,180,500)*.4);
    select_space(d,5);sprout_set(d,FXSpaceColor,colors[5]);
    sprout_reset(d);sprout_set(d,19,1);sprout_set(d,19,0);
    render(d,&other,0,Frames,251);
    assert(energy(&other,0,300)>energy(&spring,0,300)*.1);
    // Even the digit can be back up before the first render callback.
    wet=other;
    sprout_reset(d);sprout_set(d,19,1);sprout_set(d,19,0);
    select_space(d,0);sprout_set(d,FXSpaceColor,0);render(d,&other,0,Frames,127);
    for(int i=0;i<Frames;i++){
        assert(fabsf(wet.l[i]-other.l[i])<1e-5f && fabsf(wet.r[i]-other.r[i])<1e-5f);
    }
    // A new send during the silent portion must leave the old pickup ringing.
    select_space(d,5);sprout_reset(d);sprout_set(d,19,1);
    render(d,&other,0,200*Ms,127);
    select_space(d,4);render(d,&other,200*Ms,Frames,251);
    assert(energy(&other,220,500)>energy(&spring,220,500)*.9);
    sprout_set(d,19,0);select_space(d,5);
    // Repatch after the dry hit but while it is still in the lookback ring.
    sprout_reset(d);render(d,&other,0,Tap,127);
    sprout_set(d,RouteSpace,RouteB);sprout_set(d,19,1);
    render(d,&other,Tap,Frames,127);assert(energy(&other,0,1000)<1e-10);
    sprout_set(d,RouteSpace,RouteBoth);sprout_set(d,19,0);
    int fast=gate_end(d);sprout_set(d,FXSpaceColor,colors[7]);int fastColor=gate_end(d);sprout_free(d);
    d=fixture(60,0);reference(d);int slow=gate_end(d);
    sprout_set(d,FXSpaceColor,colors[7]);int slowColor=gate_end(d);sprout_free(d);
    printf("D8: half beat at 120/60 BPM ends at %d/%d ms\n",fast,slow);
    assert(fast>=247 && fast<=253 && slow>=497 && slow<=503);
    assert(fastColor>=247 && fastColor<=253 && slowColor>=497 && slowColor<=503);
    rapid_changes();
    puts("PASS: D color, 0.5.18 bypass, zero wet level, spring recall, live changes and colored gate timing");
    puts("PASS: D tap, distance, size, tail, short key, stereo block invariance, repatch and gate timing");
}
