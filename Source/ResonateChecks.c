// Offline probes only. Exercise the real stereo callback and subtract
// an identical pass with Z released, including on a silent partner.
#include "Sprout.h"
#include <math.h>
#include <stdio.h>
#include <assert.h>
#include <string.h>

enum { Step=6000, Bar=Step*16, End=Bar*2 };
typedef struct {float l[End],r[End];} Render;
static Render dry,wet[10],probe;
static const int factory[10][8]={
    {0,0,0,75,2,2,0,60},{1,0,0,90,1,1,4,62},{2,0,4,64,2,1,1,49},
    {3,0,1,86,3,2,0,57},{4,0,2,72,2,1,4,52},{5,0,0,66,2,0,1,68},
    {6,0,0,78,2,1,4,58},{7,0,2,62,2,0,0,62},{8,0,4,90,3,3,0,64},{9,0,5,96,3,2,3,51}
};
static void select_h(DSP*a,int mode){
    for(int i=0;i<8;i++)sprout_set(a,FXResMode+i,factory[mode][i]);
    // Octave is appended beyond the existing route and key-down slots.
    sprout_set(a,FXResOctave,0);
}
static DSP*fixture(unsigned pattern,int cells,int high){
    DSP*d=sprout_new();assert(d);
    for(int i=0;i<cells;i++){
        float wave[Step]={0};
        if(pattern&(1u<<i))for(int j=0;j<1900;j++)
            wave[j]=.30f*expf(-j*.0027f)*sinf((high?.95f:.014f)*j);
        if(high==2 && (pattern&(1u<<i)))for(int j=100;j<1600;j++)
            wave[j]=.33f*expf(-(j-100)*.0013f)*sinf(.015f*(j-100));
        assert(sprout_add(d,wave,wave,Step,48000,0));
    }
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,cells);sprout_set(d,31,cells==32?16:cells);
    sprout_prepare(d);return d;
}
static void capture(DSP*d,Render*x,int block,int release,int end){
    for(int i=0;i<end;){
        if(i==release)sprout_set(d,ResonateGate,0);
        int n=block;
        if(i+n>end)n=end-i;
        if(i<release && i+n>release)n=release-i;
        sprout_run(d,n,x->l+i,x->r+i);i+=n;
    }
    for(int j=0;j<end;j++){
        assert(isfinite(x->l[j]) && isfinite(x->r[j]));
        assert(fabsf(x->l[j])<=.991f && fabsf(x->r[j])<=.991f);
        if(x!=&dry){x->l[j]-=dry.l[j];x->r[j]-=dry.r[j];}
    }
}
static void render(DSP*d,Render*x,int block,int press,int release,int end){
    sprout_set(d,ResonateGate,0);sprout_reset(d);
    if(press){
        sprout_set(d,ResonateGate,1);
        if(press==2){sprout_set(d,ResonateGate,0);select_h(d,0);}
    }
    capture(d,x,block,release,end);
}
static double sum(const Render*x,const Render*y,int from,int to){
    double e=0;
    for(int i=from;i<to;i++){
        float l=x->l[i]-(y?y->l[i]:0),r=x->r[i]-(y?y->r[i]:0);
        e+=l*l+r*r;
    }
    return e;
}
static double band(const Render*x,double hz){
    double a=0,b=0;
    for(int i=0;i<12000;i++){
        a+=x->l[i]*cos(6.283185307*hz*i/48000.);
        b+=x->l[i]*sin(6.283185307*hz*i/48000.);
    }
    return a*a+b*b;
}
// A single C strike followed by silence. The fast-tap path restores the
// ordinary preset before even the first audio callback, as on digit-up.
static void octave_checks(DSP*d){
    enum { Window=12000, Change=4032 };
    assert(FXResOctave==164 && RouteResonate==162 && ResonateGate==163);
    assert(sprout_fx_default(FXResOctave)==0 && sprout_get(d,FXResOctave)==0);
    select_h(d,0);
    sprout_set(d,FXResOctave,-9);assert(sprout_get(d,FXResOctave)==-2);
    sprout_set(d,FXResOctave,9);assert(sprout_get(d,FXResOctave)==2);
    sprout_set(d,FXResLevel,151);assert(sprout_get(d,FXResLevel)==150);
    assert(sprout_get(d,RouteResonate)==RouteBoth && !sprout_get(d,ResonateGate));
    for(int oct=-2;oct<=2;oct++){
        double hz=ldexp(261.625565,oct);
        select_h(d,0);
        sprout_set(d,FXResOctave,oct);
        sprout_set(d,FXResLevel,100);
        render(d,wet,137,1,-1,Window);
        double center=band(wet,hz);
        assert(center>12*band(wet,hz*.5) && center>12*band(wet,hz*2));
        sprout_set(d,FXResLevel,150);
        render(d,wet+1,137,1,-1,Window);
        double ratio=sum(wet+1,NULL,0,Window)/sum(wet,NULL,0,Window);
        assert(ratio>1.25 && ratio<3.);
        // A single callback isolates packing from subsequent knob ramps.
        render(d,&probe,Window,2,-1,Window);
        assert(sum(&probe,wet+1,0,Window)<1.e-8);
        assert(!sprout_get(d,ResonateGate) && sprout_get(d,FXResOctave)==0);
    }
    // Changing the octave after an attack must not bend or cut its tail.
    select_h(d,0);sprout_set(d,FXResOctave,-1);
    render(d,wet,Change,1,Change,Window);
    sprout_reset(d);sprout_set(d,ResonateGate,1);
    sprout_run(d,Change,probe.l,probe.r);
    sprout_set(d,ResonateGate,0);sprout_set(d,FXResOctave,2);
    sprout_run(d,Window-Change,probe.l+Change,probe.r+Change);
    for(int i=Change;i<Window;i++){
        probe.l[i]-=dry.l[i];probe.r[i]-=dry.r[i];
    }
    assert(sum(wet,NULL,Change,Window)>.01 && sum(wet,&probe,Change,Window)<1.e-8);
    sprout_set(d,FXResLevel,0);render(d,&probe,97,1,-1,Window);
    assert(sum(&probe,NULL,0,Window)==0);
    puts("PASS: Z1 five octaves, 0/100/150% wet, fast digit restore, unchanged sounding tail");
}
// Digit release during a slow swell must never borrow the fallback
// preset's wet fader. Two slots can use the very same instrument.
static void preset_tail(DSP*d){
    const int swell[]={5,0,0,80,2,0,1,137,-1};
    const int next[]={5,6,3,40,1,3,3,4,2};
    enum { Change=2000, Window=29500 };
    sprout_resonate_preset(d,5,swell,9);
    assert(sprout_get(d,FXResLevel)==137 && sprout_get(d,FXResOctave)==-1);
    render(d,wet,127,1,Change,Window);
    assert(sum(wet,NULL,Change,Window)>.05);
    for(int i=0;i<3;i++){
        sprout_resonate_preset(d,5,swell,9);
        sprout_reset(d);sprout_set(d,ResonateGate,1);
        // 0: normal number release. 1: number and Z both released
        // before the callback. 2: deliberate live fader move.
        if(i==1){
            sprout_set(d,ResonateGate,0);
            sprout_resonate_preset(d,0,next,9);
        }
        sprout_run(d,Change,probe.l,probe.r);
        if(i==0){
            sprout_set(d,ResonateGate,0);
            sprout_resonate_preset(d,0,next,9);
        }
        if(i==2)sprout_set(d,FXResLevel,0);
        sprout_run(d,Window-Change,probe.l+Change,probe.r+Change);
        for(int j=0;j<Window;j++){
            probe.l[j]-=dry.l[j];probe.r[j]-=dry.r[j];
        }
        if(i==2)assert(sum(&probe,NULL,Change+480,Window)<1.e-9);
        else assert(sum(wet,&probe,0,Window)<1.e-8);
    }
    sprout_set(d,ResonateGate,0);
    int invalid[]={3,1,0,85,1,3,0,100,3};
    sprout_resonate_preset(d,0,invalid,9);
    assert(sprout_get(d,FXResMode)==5 && sprout_get(d,FXResLevel)==0);
    puts("PASS: Z preset-level retention on a swell, same-mode digit release, valid live ride and atomic invalid-patch rejection");
}
// Same-slot wet edits during attack analysis and before a dotted repeat.
// Releasing a borrowed digit must still preserve its entire pending response.
static void pending_level(DSP*d){
    const int modes[]={0,1,6},changes[]={64,256,2048};
    double residual[3];
    for(int k=0;k<3;k++){
        int mode=modes[k],change=changes[k];
        int row[9]={0};memcpy(row,factory[mode],sizeof factory[mode]);
        row[7]=100;
        sprout_resonate_preset(d,mode,row,9);
        render(d,wet,113,1,-1,Bar);
        assert(sum(wet,NULL,k==2?3*Step:change,Bar)>.01);
        for(int borrow=0;borrow<=1;borrow++){
            sprout_set(d,ResonateGate,0);sprout_reset(d);
            sprout_set(d,ResonateGate,1);
            sprout_run(d,change,probe.l,probe.r);
            if(borrow){
                row[7]=0;
                sprout_resonate_preset(d,mode+1,row,9);
            }else sprout_set(d,FXResLevel,0);
            sprout_run(d,Bar-change,probe.l+change,probe.r+change);
            for(int j=0;j<Bar;j++){
                probe.l[j]-=dry.l[j];probe.r[j]-=dry.r[j];
            }
            if(borrow)assert(sum(&probe,wet,0,Bar)<1.e-8);
            else{
                residual[k]=sum(&probe,NULL,change+480,Bar);
                if(k==2)assert(sum(&probe,NULL,change,change+480)>.0001);
                sprout_set(d,FXResLevel,100);
            }
        }
    }
    fprintf(stderr,"Z wet mute residual energy: pluck %.6g bass %.6g dotted %.6g\n",residual[0],residual[1],residual[2]);
    for(int k=0;k<3;k++)assert(residual[k]<1.e-9);
    puts("PASS: Z live mute covers pending attacks and delayed taps, preserves other slots and sounding fade");
}
// Ignore stereo position and gain. Compare the sound after the attack,
// without prescribing the pitches or order of the chord changes.
static double similarity(const Render*x,int i,const Render*y,int j,int count){
    double xx=0,yy=0,xy=0;
    for(int n=0;n<count;n++){
        double a=x->l[i+n]+x->r[i+n],b=y->l[j+n]+y->r[j+n];
        xx+=a*a;yy+=b*b;xy+=a*b;
    }
    assert(xx>.01 && yy>.01);
    return xy/sqrt(xx*yy);
}
static void phrase_checks(void){
    // Six identical single-hit bars. A changing pan or velocity alone
    // should not pass. A reset must replay the same progression.
    DSP*a=fixture(1,16,0);
    render(a,&dry,193,0,-1,End);
    for(int mode=4;mode<=7;mode+=3){
        select_h(a,mode);sprout_set(a,FXResDensity,100);
        render(a,wet,97,1,-1,End);
        for(int i=1;i<3;i++)capture(a,wet+i,97,-1,End);
        int changed=0;
        for(int i=0;i<3;i++){
            if(!i)render(a,&probe,509,1,-1,End);
            else capture(a,&probe,509,-1,End);
            assert(sum(&probe,wet+i,0,End)<1.e-8);
            for(int j=0;j<End;j+=Bar){
                if(mode==4)assert(sum(wet+i,NULL,j+12*Step,j+Bar)<1.e-8);
                changed+=similarity(wet,Step,wet+i,j+Step,2*Step)<.97;
            }
        }
        assert(changed>=2);
    }
    sprout_free(a);
    puts("PASS: Z5/Z8 harmony evolves over six bars, deterministic across reset and buffer sizes");
    // A stops at step 6. B first plays at step 24, more than a bar
    // later. Keep every onset and stroke count identical, but excite a
    // different contour with a brighter call. The silent gap excludes
    // leftover audio, and routing Z to B alone must remove the influence.
    for(int i=0;i<2;i++){
        a=fixture(0x55u,32,i);
        DSP*b=fixture(0x55000000u,32,1);
        sprout_pair(a,b);
        select_h(a,8);sprout_set(a,FXResDensity,100);
        render(a,&dry,179,0,-1,End);
        render(a,wet+i,107,1,-1,End);
        assert(sum(wet+i,NULL,Bar,24*Step)<1.e-8);
        render(a,&probe,503,1,-1,End);
        assert(sum(&probe,wet+i,0,End)<1.e-8);
        sprout_set(a,RouteResonate,RouteB);
        render(a,wet+2+i,107,1,-1,End);
        assert(sum(wet+2+i,NULL,0,24*Step)<1.e-8);
        assert(sum(wet+2+i,NULL,24*Step,End)>.01);
        sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    }
    assert(sum(wet+2,wet+3,24*Step,End)<1.e-8);
    assert(similarity(wet,24*Step,wet+1,24*Step,8*Step)<.97);
    puts("PASS: Z9 delayed reply remembers the other lane only on A+B, with silent rests");
}
int main(void){
    phrase_checks();
    DSP*a=fixture(1,16,0);
    assert(sprout_get(a,RouteResonate)==RouteBoth && !sprout_get(a,ResonateGate));
    for(int i=0;i<8;i++)assert(sprout_get(a,FXResMode+i)==factory[0][i]);
    render(a,&dry,177,0,-1,Bar);
    octave_checks(a);preset_tail(a);pending_level(a);
    for(int m=0;m<10;m++){
        select_h(a,m);render(a,wet+m,113,1,760,Bar);
        double energy=sum(wet+m,NULL,0,Bar);
        printf("Z%d energy %.3f\n",m+1,energy);
        assert(energy>.02 && energy<2500 && sum(wet+m,NULL,760,Bar)>.01);
        render(a,&probe,509,1,760,Bar);
        assert(sum(wet+m,&probe,0,Bar)<1.e-8);
        for(int prior=0;prior<m;prior++)assert(sum(wet+m,wet+prior,0,Bar)>.05);
    }
    // Tonal center C4 then A4. Z6 converges at the next quarter in 4/4.
    assert(band(wet,261.626)>30*band(wet,440));
    select_h(a,0);sprout_set(a,FXResRoot,9);render(a,&probe,512,1,-1,Bar);
    assert(band(&probe,440)>30*band(&probe,261.626));
    assert(sum(wet+5,NULL,21000,24000)>20*sum(wet+5,NULL,0,3000));
    assert(sum(wet+6,NULL,18200,20000)>8*sum(wet+6,NULL,16000,17800));
    select_h(a,2);render(a,&probe,231,2,-1,Bar);
    assert(sum(&probe,NULL,0,Bar)>.01 && band(&probe,261.626)>band(&probe,440));
    // Switching colour is independent of note mode and the detector.
    select_h(a,0);
    for(int i=0;i<5;i++){
        sprout_set(a,FXResColor,i);render(a,wet+i,229,1,-1,Bar);
        for(int j=0;j<i;j++)assert(sum(wet+i,wet+j,0,Bar)>.01);
    }
    for(int k=0;k<3;k++){
        select_h(a,0);sprout_set(a,RouteResonate,k==0?RouteB:RouteBoth);
        if(k) sprout_set(a,k==1?FXResDensity:FXResLevel,0);
        render(a,&probe,251,1,-1,Bar);assert(sum(&probe,NULL,0,Bar)==0);
    }
    sprout_free(a);
    puts("PASS: Z 10 modes, actual trigger and release, bounded output, tuning, swell, dotted taps, null controls and block invariance");
    // Silence, a late first beat, new notes after key-up and an isolated
    // high hit in bass mode. The detector itself must not excite a gap.
    a=fixture(1<<4,16,1);
    render(a,&dry,129,0,-1,Bar);
    render(a,&probe,511,1,1000,Bar);
    assert(sum(&probe,NULL,0,Bar)==0);
    select_h(a,1);render(a,&probe,137,1,-1,Bar);
    assert(sum(&probe,NULL,0,Bar)==0);
    select_h(a,0);sprout_set(a,FXResDensity,100);
    render(a,&probe,113,1,-1,Bar);
    assert(sum(&probe,NULL,0,4*Step)==0 && sum(&probe,NULL,4*Step,Bar)>.01);
    sprout_free(a);
    a=fixture(1,16,2);
    render(a,&dry,173,0,-1,Bar);select_h(a,1);
    render(a,&probe,113,1,-1,Bar);
    assert(sum(&probe,NULL,0,Bar)>.5); // Beater followed by a kick body.
    sprout_free(a);
    a=fixture(0x3fff,14,0);
    DSP*b=fixture(0x155,10,1);
    sprout_pair(a,b);
    sprout_deck_ticks(a,40);sprout_deck_ticks(b,24);
    sprout_meter(a,(1<<24)|(7<<8)|21,0);
    sprout_meter(b,(1<<24)|(5<<8)|5,0);
    render(a,&dry,127,0,-1,End);
    for(int m=0;m<10;m++){
        select_h(a,m);sprout_set(a,FXResDensity,100);
        render(a,wet+m,113,1,-1,End);
        render(a,&probe,521,1,-1,End);
        assert(sum(wet+m,NULL,0,End)>1);
        assert(sum(wet+m,&probe,0,End)<1.e-8);
    }
    // B's answer changes when A was heard. Simply adding an isolated
    // low part and an isolated high part must not recreate Z9.
    select_h(a,8);sprout_set(a,FXResDensity,100);
    sprout_set(a,RouteResonate,RouteA);render(a,&probe,113,1,-1,End);
    sprout_set(a,RouteResonate,RouteB);render(a,wet,113,1,-1,End);
    for(int j=0;j<End;j++){
        probe.l[j]+=wet->l[j];probe.r[j]+=wet->r[j];
    }
    assert(sum(&probe,wet+8,0,End)>1.);
    select_h(a,0);sprout_set(a,FXResDensity,100);sprout_set(a,RouteResonate,RouteA);
    render(a,&probe,127,1,-1,End);
    sprout_set(a,FXResDivision,0);render(a,wet,127,1,-1,End);
    assert(sum(&probe,NULL,0,End)>1.25*sum(wet,NULL,0,End));
    sprout_set(a,FXResDivision,2);
    render(a,wet,127,1,-1,End);
    sprout_set(a,FXResScale,3);render(a,&probe,127,1,-1,End);
    assert(sum(wet,&probe,0,End)>.1);
    sprout_set(a,FXResMode,3);sprout_set(a,FXResRange,1);render(a,wet,127,1,-1,End);
    sprout_set(a,FXResRange,3);render(a,&probe,127,1,-1,End);
    assert(sum(wet,&probe,0,End)>.1);
    puts("PASS: Z five independent colors, bright kick attacks, melodic dialogue, scale and register changes");
    // Combine mismatched clocks, dense attacks and high partials on both
    // lanes. render() checks finite stereo samples and the output bound.
    sprout_set(a,RouteResonate,RouteBoth);
    for(int oct=-2;oct<=2;oct+=4)for(int mode=0;mode<10;mode++){
        select_h(a,mode);
        sprout_set(a,FXResRoot,oct<0?0:11);sprout_set(a,FXResOctave,oct);
        sprout_set(a,FXResRange,3);sprout_set(a,FXResDensity,100);
        sprout_set(a,FXResLevel,150);sprout_set(a,FXResDivision,2);
        render(a,wet,101,1,-1,Bar);
        render(a,&probe,467,1,-1,Bar);
        assert(sum(wet,NULL,0,Bar)>.01 && sum(wet,&probe,0,Bar)<1.e-8);
    }
    puts("PASS: Z 10 modes at both octave extremes and maximum wet across I/O sizes");
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    puts("PASS: Z rests, bass selectivity, A 7/8 at 0.75x vs B 5/8 at 1.25x, independent trigger spacing");
}
