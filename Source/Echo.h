#pragma once
#include <math.h>
#include <string.h>

// A parallel throw. The input is never attenuated or written back into
// itself. Only the two returns circulate. No excitation in silence.
enum { TapeMask=131071, FadeN=1250, Look=3840 };
typedef struct {float band,low;} EchoFilter;
typedef struct {float a1,a2,a3,mix,bandMix;} EchoSweep;
// Each throw retains its own clock. Mod Rate is free-running in Hz, independent
// of BPM, tap changes and block size. Depth opens a seven-octave sweep
// (80 Hz to 10.24 kHz), increasing resonance and narrowing to a wah.
static inline EchoSweep echo_sweep(double*phase,float rate,float depth){
    double cycle=*phase;
    *phase+=rate/48000.0;
    if(*phase>=1)*phase-=1;
    if(depth<=0)return (EchoSweep){0};
    float hz=80.f*exp2f(3.5f*(1.f+depth*cosf(6.28318530718f*(float)cycle)));
    float g=tanf((3.14159265359f/48000.f)*hz);
    float damping=1.25f-.93f*depth;
    float a1=1.f/(1.f+g*(g+damping)),a2=g*a1;
    return (EchoSweep){a1,a2,g*a2,depth*(2.f-depth),.85f*depth};
}
// Trapezoidal state-variable filter. Each stereo channel and each send
// has its own history. The resonant output never feeds back into the tape.
static inline float echo_filter(EchoFilter*f,float x,EchoSweep s){
    float v=x-f->low;
    float band=s.a1*f->band+s.a2*v;
    float low=f->low+s.a2*f->band+s.a3*v;
    f->band=2.f*band-f->band;
    f->low=2.f*low-f->low;
    if(fabsf(f->band)<1.e-20f)f->band=0;
    if(fabsf(f->low)<1.e-20f)f->low=0;
    float filtered=low+(band-low)*s.bandMix;
    return x+(filtered-x)*s.mix;
}
#include "EchoColor.h"

// Carry a complete tap across the UI/render boundary in one atomic word.
typedef struct {int division,type,level,feedback,tone,rate,depth,color;} EchoPatch;
static inline EchoPatch echo_patch(const _Atomic int*v){
    return (EchoPatch){v[FXDivision],v[FXEchoColorType],v[FXEchoLevel],v[FXFeedback],
                       v[FXEchoTone],v[FXModRate],v[FXModDepth],v[FXEchoColor]};
}
static inline uint64_t echo_pack(EchoPatch p){
    return p.division | (p.type<<4) | (p.level<<8) | (p.feedback<<16) |
           ((uint64_t)p.tone<<24) | ((uint64_t)p.rate<<32) |
           ((uint64_t)p.depth<<48) | ((uint64_t)p.color<<56);
}
static inline EchoPatch echo_unpack(uint64_t p){
    return (EchoPatch){p&15,(p>>4)&15,(p>>8)&255,(p>>16)&255,(p>>24)&255,
                       (p>>32)&65535,(p>>48)&255,p>>56};
}
typedef struct {
    EchoColor color;
    EchoPatch patch;
    FXRamp level,feedback,tone,modRate,modDepth;
    double modPhase;
    int target;
    float pastL[TapeMask+1],pastR[TapeMask+1],gate[TapeMask+1],left[TapeMask+1],right[TapeMask+1];
    float loL,loR,bassL,bassR,open,pressure,meter,launch;
    int now,back,fade,hold,pressed,live,attack;
    unsigned pos,sourceFrames;
    int held;
    float dark;
    EchoFilter filter[2];
} Echo;
// A routing change closes the old input gate, not the return. Keep the
// feedback tape and sends already committed to it, including delayed hits.
static inline void echo_repatch(Echo*t){
    t->sourceFrames=0;
    t->hold=t->pressed=t->attack=0;
    t->open=t->launch=0;
}
static inline int echo_frames(int bpm10,int division){
    static const int lengths[]={150,200,300,450,400,100,225,600,900};
    return (int)round(48000.0*lengths[division]/fmax(400,fmin(2400,bpm10)));
}
static inline void echo_change(Echo*t){
    t->back=t->now;t->now=t->target;t->fade=FadeN;
}
// A released number restores the panel, not the sound already in flight.
// Reopening or holding E follows edits and new digits. Tempo remains live.
static inline void echo_controls(Echo*t,int bpm10,EchoPatch p,int sending){
    int reset=!t->now;
    if(t->live && !sending)p=t->patch;
    t->patch=p;
    fx_target(&t->level,p.level*.01f,reset);
    fx_target(&t->feedback,p.feedback*.01f,reset);
    fx_target(&t->tone,(p.tone-50)*.004f,reset);
    fx_target(&t->modRate,p.rate*.01f,reset);
    fx_target(&t->modDepth,p.depth*.01f,reset);
    t->target=echo_frames(bpm10,p.division);
    if(!t->live){t->back=t->now=t->target;t->fade=0;}
    else if(t->target!=t->now&&!t->fade)echo_change(t);
}
// The return saturates progressively as feedback reaches unity.
static inline float tape_clip(float x){
    float a=fabsf(x);
    if(a>.85f)return copysignf(.68f-.08f/(1+6*(a-.85f)),x);
    return x*(1.0f-.40708f*x*x);
}
static inline float interp(const float*ring,unsigned p,float frac){
    return ring[p]+frac*(ring[(p-1)&TapeMask]-ring[p]);
}
typedef struct {float l,r;} Pair;
static inline Pair echo_read(Echo*t,unsigned i,int delay,float motion,float feedback){
    int shift=(int)floorf(motion);
    float frac=motion-shift;
    unsigned p=(i-delay-shift)&TapeMask;
    // An opening throw briefly hears the previous delay-length of tape.
    // A separate, time-aligned send catches the current hit including its attack.
    unsigned look=delay>Look+64?Look:delay-64;
    float gate=fmaxf(t->launch*.72f,t->gate[(p+look)&TapeMask]);
    // Look-ahead and the opening sweep must never expose the old lane's
    // unthrown audio. Past the boundary only its original gate is valid.
    unsigned age=delay+shift;
    if(age>=t->sourceFrames)gate=t->gate[p];
    float inputFrac=age+1==t->sourceFrames?0.f:frac;
    float a=interp(t->pastL,p,inputFrac),b=interp(t->pastR,p,inputFrac);
    // A sustained throw settles below unity. The E key alone drives this feedback.
    float fb=.726f+(.375f-.206f*t->dark)*t->pressure-.067f*t->dark*(1-t->pressure);
    fb*=feedback;
    Pair v={gate*(.92f*a+.48f*b)+fb*interp(t->right,p,frac),
            gate*(.36f*b-.18f*a)+fb*interp(t->left,p,frac)};
    return v;
}
// Return only the echo. The original stereo signal is never overwritten.
static inline Pair echo_process(Echo*t,float a,float b,int on){
    int hot=t->live>0;
    float feedback=fx_next(&t->feedback),tone=fx_next(&t->tone),level=fx_next(&t->level);
    float rate=fx_next(&t->modRate),depth=fx_next(&t->modDepth);
    EchoSweep sweep=echo_sweep(&t->modPhase,rate,hot||on?depth:0);
    unsigned i=t->pos++&TapeMask;
    t->pastL[i]=a;t->pastR[i]=b;
    if(t->sourceFrames<=TapeMask)t->sourceFrames++;
    if(on&&!t->pressed){t->hold=14600;t->attack=t->patch.division==5?0:6100;}
    if(on&&t->hold<Look+1900)t->hold=Look+1900;
    t->pressed=on;
    int feed=on||t->hold>0;
    if(t->hold>0)t->hold--;
    if(feed){
        int remaining=19*t->now+Look;
        if(t->held>11040 && remaining<12*48000)remaining=12*48000;
        if(remaining>t->live)t->live=remaining;
    }
    if(!t->live){
        t->gate[i]=t->left[i]=t->right[i]=0;
        return (Pair){0,0};
    }
    t->live--;
    // Fast injection, longer holds drive the cross-feedback circuit.
    t->open+=((float)feed-t->open)*(feed?.011f:.002f);
    t->launch+=((float)feed-t->launch)*(feed?.004f:.00046f);
    t->pressure+=((float)on-t->pressure)*(on?.000048f:.000079f);
    if(!feed&&t->open<1e-6f)t->open=0;
    if(!feed&&t->launch<1e-6f)t->launch=0;
    if(!on&&t->pressure<1e-6f)t->pressure=0;
    t->gate[i]=t->open;
    // A short tape-speed sweep on the wet head only. It settles back on grid.
    float motion=0;
    if(t->attack>0){
        float u=1-t->attack--/6100.f;
        float arc=u*(1-u);
        motion=6200.f*arc*arc;
    }
    Pair v=echo_read(t,i,t->now,motion,feedback);
    if(t->fade){
        float u=t->fade--/(float)FadeN;
        u=u*u*(3-2*u);
        Pair q=echo_read(t,i,t->back,motion,feedback);
        v.l+=u*(q.l-v.l);v.r+=u*(q.r-v.r);
        if(!t->fade && t->target!=t->now)echo_change(t);
    }
    // DC / kick rejection and progressive treble loss in the loop.
    float x=tape_clip(v.l),y=tape_clip(v.r);
    t->bassL+=.0142f*(x-t->bassL);
    t->bassR+=.0142f*(y-t->bassR);
    float lp=.538f-.084f*t->pressure-.155f*t->dark;
    lp+=tone;
    t->loL+=lp*(x-t->bassL-t->loL);
    t->loR+=lp*(y-t->bassR-t->loR);
    // Select once for both paths. Dub affects only future repeats.
    DColorRack*rack=&t->color.rack;
    d_select(rack,t->patch.type,t->patch.color,hot);
    float sendL=t->loL,sendR=t->loR;
    echo_write_color(rack,&sendL,&sendR);
    t->left[i]=sendL;t->right[i]=sendR;
    // Reproduce the previous long-press tape tone without referencing D.
    if(on){if(t->held<129600)t->held++;}else t->held=0;
    float h=fmaxf(0.f,(t->held-14400.f)/115200.f);
    t->dark=fmaxf(h*h*(3-2*h),t->dark*.999976f);
    float mix=(1.12f+.095f*t->pressure-.35f*t->dark)*fminf(1.f,t->live/960.f);
    // -3 dB at both stereo returns, after the feedback loop. Preserve
    // the throw, tape drive, decay and independent dry path.
    mix*=.707945784f;
    Pair wet={t->loL,t->loR};
    if(sweep.mix>0){
        wet.l=echo_filter(t->filter,wet.l,sweep);
        wet.r=echo_filter(t->filter+1,wet.r,sweep);
    }
    if(!t->live || !sweep.mix)memset(t->filter,0,sizeof t->filter);
    echo_color(&t->color,t->now,&wet.l,&wet.r);
    wet.l*=mix;wet.r*=mix;
    t->meter=fmaxf(fmaxf(fabsf(wet.l),fabsf(wet.r)),t->meter*.99982f);
    if(!t->live)t->loL=t->loR=t->bassL=t->bassR=t->meter=t->dark=0;
    if(!t->live){t->color.rack=(DColorRack){0};t->color.phase=0;}
    wet.l*=level;wet.r*=level;
    return wet;
}
