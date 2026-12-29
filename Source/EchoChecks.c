// E through the actual stereo bus. Subtract an identical run with E up.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

enum { KeyE=14, End=81000, MaxFrames=110000, MaxStep=720000/40 };
typedef struct {float l[MaxFrames],r[MaxFrames];} Audio;
static Audio dry,plain,check,colors[8];
static float hit[MaxStep],rest[MaxStep];

static double energy(const Audio*a,const Audio*b,int from,int to){
    double sum=0;
    for(int i=from;i<to;i++){
        float l=a->l[i]-(b?b->l[i]:0),r=a->r[i]-(b?b->r[i]:0);
        sum+=l*l+r*r;
    }
    return sum;
}
static void render(DSP*d,Audio*a,int end,int block){
    assert(end<=MaxFrames);
    for(int i=0;i<end;i+=block)sprout_run(d,end-i<block?end-i:block,a->l+i,a->r+i);
    for(int i=0;i<end;i++){
        assert(isfinite(a->l[i]) && isfinite(a->r[i]));
        assert(fabsf(a->l[i])<=.991f && fabsf(a->r[i])<=.991f);
        if(a!=&dry){a->l[i]-=dry.l[i];a->r[i]-=dry.r[i];}
    }
}
static DSP*source(int bpm,int end,float*input){
    DSP*d=sprout_new();assert(d);
    int step=720000/bpm;
    assert(step<=MaxStep && end<16*step); // No second downbeat in the measurement.
    for(int i=0;i<16;i++){
        float*p=i?rest:input;
        assert(sprout_add(d,p,p,step,48000,0));
    }
    sprout_set(d,0,bpm*10);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);sprout_reset(d);render(d,&dry,end,211);
    if(input==rest)assert(energy(&dry,NULL,0,end)<1e-10);
    else assert(energy(&dry,NULL,0,960)>.01);
    return d;
}
static DSP*fixture(int bpm,int end,int silent){
    unsigned seed=35;
    for(int i=0;i<720;i++){
        seed=seed*1664525u+1013904223u;
        hit[i]=expf(-i*.005f)*(.16f*(int)seed/2147483648.f+.17f*sinf(.054f*i));
    }
    return source(bpm,end,silent?rest:hit);
}
static void select_echo(DSP*d,int note,int type,int amount){
    sprout_set(d,FXDivision,note);sprout_set(d,FXEchoColorType,type);sprout_set(d,FXEchoColor,amount);
    assert(sprout_get(d,FXDivision)==note && sprout_get(d,FXEchoColorType)==type);
    assert(sprout_get(d,FXEchoColor)==amount);
}
static void tap(DSP*d,Audio*a,int end,int block,int restore){
    sprout_reset(d);sprout_set(d,KeyE,1);sprout_set(d,KeyE,0);
    if(restore)select_echo(d,3,0,0); // Digit and E both up before the first callback.
    render(d,a,end,block);
}
static void timing(DSP*d,int note,int frames){
    select_echo(d,note,0,0);
    tap(d,&check,frames+1500,127,0);
    // The opening tape bend delays short notes by at most 388 samples.
    assert(energy(&check,NULL,0,frames-1)<1e-9);
    assert(energy(&check,NULL,frames-1,frames+525)>1e-5);
}
// Measure one short chord of probe sines at each repeat. Refer both edges
// to the mid band and to the uncolored tape, cancelling its natural decay,
// high-pass and ping-pong alternation.
enum { Dub=5, Probe=3840 };
static double band(const Audio*a,int start,int hz){
    double reL=0,imL=0,reR=0,imR=0;
    for(int i=0;i<Probe;i++){
        double phase=6.283185307179586*hz*i/48000;
        double x=cos(phase),y=sin(phase);
        reL+=a->l[start+i]*x;imL+=a->l[start+i]*y;
        reR+=a->r[start+i]*x;imR+=a->r[start+i]*y;
    }
    return reL*reL+imL*imL+reR*reR+imR*imR;
}
static double edge(const Audio*a,int start,int hz){
    double mid=band(a,start,975),side=band(a,start,hz);
    assert(mid>1e-6 && side>0);
    return 10*log10(side/mid);
}
static void dub_tail(void){
    static float probe[MaxStep];
    for(int i=0;i<Probe;i++){
        double t=6.283185307179586*i/48000;
        double env=.5-.5*cos(t*48000/Probe);
        probe[i]=.025*env*(sin(t*175)+sin(t*975)+sin(t*5575));
    }
    enum { Last=81000 };
    DSP*d=source(120,Last,probe);
    for(int j=0;j<2;j++){
        int note=j?3:2,delay=j?18000:12000;
        sprout_set(d,FXFeedback,93);
        for(int i=0;i<3;i++){
            select_echo(d,note,Dub,50*i);
            tap(d,colors+i,Last,113,0);
        }
        assert(energy(colors,NULL,delay,delay+Probe)>.001);
        // The first return stays completely clean for every intensity.
        for(int i=1;i<=2;i++)assert(energy(colors+i,colors,0,2*delay)==0);
        for(int k=0;k<2;k++){
            int hz=k?5575:175;
            double last=0;
            for(int repeat=2;repeat<=4;repeat++){
                int at=repeat*delay;
                double ref=edge(colors,at,hz);
                double half=edge(colors+1,at,hz)-ref,full=edge(colors+2,at,hz)-ref;
                printf("Dub %d frames, repeat %d, %d Hz vs mid, 50/100%%: %+.2f/%+.2f dB\n",
                       delay,repeat,hz,half,full);
                assert(half<0 && full<half && full<last);
                last=full;
            }
        }
        // Mod remains independently audible on top. Its first return
        // should match Mod alone, later returns should retain Dub.
        sprout_set(d,FXModRate,19);sprout_set(d,FXModDepth,44);
        select_echo(d,note,Dub,0);tap(d,&plain,Last,211,0);
        select_echo(d,note,Dub,100);tap(d,&check,Last,509,1);
        assert(energy(&plain,&check,0,2*delay)==0);
        assert(energy(&plain,&check,2*delay,Last)>1e-5);
        assert(energy(&check,colors+2,delay,2*delay)>1e-5);
        sprout_set(d,FXModDepth,0);
        sprout_set(d,FXFeedback,0);
        select_echo(d,note,Dub,0);tap(d,&plain,Last,113,0);
        select_echo(d,note,Dub,100);tap(d,&check,Last,211,0);
        assert(energy(&plain,&check,0,Last)==0);
    }
    sprout_free(d);
    puts("PASS: Dub clean first echo, cumulative bandwidth loss, amount, Mod and zero feedback");
}
int main(void){
    // Sixteenth, eighth triplet, eighth, dotted eighth, quarter triplet,
    // sixteenth triplet, dotted sixteenth, quarter, dotted quarter.
    static const int delay120[]={6000,8000,12000,18000,16000,4000,9000,24000,36000};
    DSP*d=fixture(120,End,0);
    assert(sprout_fx_default(FXEchoColor)==0);
    for(int i=0;i<9;i++)timing(d,i,delay120[i]);
    for(int n=0;n<9;n++){
        select_echo(d,n,0,0);tap(d,&plain,End,113,0);
        double ref=energy(&plain,NULL,0,End);assert(ref>.001);
        for(int i=0;i<8;i++){
            select_echo(d,n,i,0);tap(d,&check,End,113,0);
            assert(energy(&check,&plain,0,End)<1e-9);
            select_echo(d,n,i,85);tap(d,colors+i,End,113,0);
            // Keep the wet energy of this drum within 3 dB when switching.
            double ratio=energy(colors+i,NULL,0,End)/ref;
            assert(ratio>.50 && ratio<2.0);
            assert(energy(colors+i,&plain,0,End)>ref*1e-5);
            for(int j=0;j<i;j++)assert(energy(colors+i,colors+j,0,End)>ref*1e-5);
            tap(d,&check,End,509,1);
            assert(energy(&check,colors+i,0,End)<1e-9);
        }
    }
    select_echo(d,2,6,100);sprout_set(d,FXEchoLevel,0);tap(d,&check,End,173,0);
    assert(energy(&check,NULL,0,End)<1e-10);sprout_free(d);
    d=fixture(120,End,1);
    for(int i=0;i<8;i++){
        select_echo(d,2,i,100);tap(d,&check,End,211,0);
        assert(energy(&check,NULL,0,End)<1e-10);
    }
    sprout_free(d);
    d=fixture(40,MaxFrames,0);timing(d,8,108000);sprout_free(d);
    d=fixture(240,3500,0);timing(d,5,2000);sprout_free(d);
    dub_tail();
    puts("PASS: E 9 divisions x 8 colors, 40/240 BPM, wet level, 0% null, zero wet, silence, quick recall, 113/509 frames");
    return 0;
}
