#pragma once
#include "PerformanceSpace.h"

// The two E sends keep independent histories. Only Dub touches the
// feedback copy. All other colors process the monitored return.
enum { ETape, EDrive, EFifth, EPan, EOctave, EDub, ERing, ELoFi };
typedef struct {
    DColorRack rack;
    DColorHistory wet;
    double phase; // one turn in four repeats
} EchoColor;

// Only the copy on its way back to the tape is aged. A fresh attack
// always gets the uncolored first return, even under a sustained E.
// Bounded head compression, then a little symmetric truncation before
// filtering. Neither stage adds energy or seeds noise as a tail dies.
static inline float echo_dub_sample(DColor*c,int ch,float x,float amount){
    float head=x/sqrtf(1.f+3.f*x*x);
    float grain=truncf(head*128.f)*(1.f/128.f);
    head+=.21f*(grain-head);
    // TPT one-poles at 290 Hz and 3.35 kHz (48 kHz). No resonant
    // boost: the same pair narrows the spectrum again on every trip.
    float thin=head-fx_split(head,c->previous+ch,.018629104f);
    float band=fx_split(thin,c->pickup+ch,.182231114f);
    return x+amount*(band-x);
}
static inline void echo_write_color(DColorRack*s,float*l,float*r){
    // Share the existing color crossfade, with independent memories
    // for each stereo send. Run once per write, never per read head.
    float old=d_old_weight(s);
    DColor*c=NULL;
    float amount=0;
    if(s->type==EDub){c=&s->active;amount=c->mix*(1.f-old);}
    else if(s->remaining && s->previous==EDub){c=&s->old;amount=c->mix*old;}
    if(amount>0){
        *l=echo_dub_sample(c,0,*l,amount);
        *r=echo_dub_sample(c,1,*r,amount);
    }
}

static inline void echo_paint(DColor*c,int type,DRead tap,float phase,float*l,float*r){
    float m=c->mix;
    if(m<=0)return;
    float a=*l,b=*r;
    switch(type){
    case ETape: {
        // Soften the very top before driving the two tape channels.
        c->pickup[0]+=.32f*(a-c->pickup[0]);
        c->pickup[1]+=.32f*(b-c->pickup[1]);
        a=.28f*a+.096f*d_drive(c->previous,c->pickup[0],6.f+7.f*m);
        b=.28f*b+.096f*d_drive(c->previous+1,c->pickup[1],6.f+7.f*m);
        break;
    }
    case EDrive: {
        float x=a+.8f*(a-c->pickup[0]),y=b+.8f*(b-c->pickup[1]);
        c->pickup[0]+=.18f*(a-c->pickup[0]);
        c->pickup[1]+=.18f*(b-c->pickup[1]);
        a=.26f*a+.062f*d_drive(c->previous,x,12.f+24.f*m);
        b=.26f*b+.062f*d_drive(c->previous+1,y,12.f+24.f*m);
        break;
    }
    case EFifth: {
        float u=0,w=0;
        d_modes(c,0,.5f*(a+b),&u,&w);
        a=.69f*a+.052f*d_drive(c->previous,u,3.3f);
        b=.69f*b+.052f*d_drive(c->previous+1,w,3.3f);
        break;
    }
    case EPan: {
        // Reverse the tape's usual L/R order. Preserve a little side
        // information to keep wide input from cancelling when summed.
        float pan=.98f*cosf(12.56637061f*phase);
        float mid=.91f*(a+b),side=.1f*(a-b);
        a=mid*sqrtf(.5f+.5f*pan)+side;
        b=mid*sqrtf(.5f-.5f*pan)-side;
        break;
    }
    case EOctave:
        // Keep the attack on the grid under overlapping double-speed heads.
        a=.65f*a+1.17f*d_octave(tap,NULL,0);
        b=.65f*b+1.17f*d_octave(tap,NULL,1);
        break;
    case EDub:return; // Already applied on the write to the feedback tape.
    case ERing:
        a*=1.52f*d_wave(c->phase,147.f);
        b*=1.52f*d_wave(c->phase+1,220.5f);
        break;
    case ELoFi: {
        // Average a short aperture before decimation. Symmetric rounding
        // gives a true silent code, with no hiss or DC in empty space.
        c->pickup[0]+=.45f*(a-c->pickup[0]);
        c->pickup[1]+=.45f*(b-c->pickup[1]);
        if(c->phase[0]<=0){
            float levels=256.f-224.f*m;
            c->previous[0]=roundf(c->pickup[0]*levels)/levels;
            c->previous[1]=roundf(c->pickup[1]*levels)/levels;
            c->phase[0]=2.f+floorf(10.f*m);
        }
        c->phase[0]-=1;
        a=.21f*a+1.09f*c->previous[0];
        b=.21f*b+1.09f*c->previous[1];
        break;
    }
    }
    *l+=m*(a-*l);*r+=m*(b-*r);
}
static inline void echo_color(EchoColor*s,int delay,float*l,float*r){
    DColorRack*rack=&s->rack;
    unsigned i=rack->cursor&4095;
    s->wet[0][i]=*l;s->wet[1][i]=*r;
    DRead tap={s->wet,rack->cursor++,rack->valid};
    if(rack->valid<4096)rack->valid++;
    float left=*l,right=*r;
    echo_paint(&rack->active,rack->type,tap,s->phase,l,r);
    if(rack->remaining){
        echo_paint(&rack->old,rack->previous,tap,s->phase,&left,&right);
        float old=d_old_weight(rack);
        *l+=old*(left-*l);*r+=old*(right-*r);
        rack->remaining--;
    }
    s->phase+=.25/delay;
    if(s->phase>=1)s->phase-=1;
}
