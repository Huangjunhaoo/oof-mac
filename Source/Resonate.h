#pragma once
// Z, 48 kHz. Each lane listens only to its own post-fader drum signal.
// The short strike excites three damped modes. No free-running sequence.
typedef struct {int mode,root,scale,density,range,division,color,level,octave,slot;} ResPatch;
static inline ResPatch res_patch(const _Atomic int*v){
    return (ResPatch){v[FXResMode],v[FXResRoot],v[FXResScale],v[FXResDensity],
                      v[FXResRange],v[FXResDivision],v[FXResColor],v[FXResLevel],v[FXResOctave],0};
}
static inline uint64_t res_pack(ResPatch p){
    return p.mode | p.root<<4 | p.scale<<8 | p.density<<12 | p.range<<19 |
           p.division<<21 | p.color<<23 | ((uint64_t)p.level<<26) | ((uint64_t)(p.octave+2)<<34) |
           ((uint64_t)p.slot<<37);
}
static inline ResPatch res_unpack(uint64_t n){
    return (ResPatch){n&15,(n>>4)&15,(n>>8)&7,(n>>12)&127,(n>>19)&3,(n>>21)&3,(n>>23)&7,(n>>26)&255,(int)((n>>34)&7)-2,(n>>37)&15};
}
static const int res_sizes[]={5,5,7,7,7,6};
static inline int res_key(ResPatch p,int degree){
    static const int semitone[6][7]={
        {0,3,5,7,10},{0,2,4,7,9},{0,2,3,5,7,8,10},
        {0,2,4,5,7,9,11},{0,2,3,5,7,9,10},{0,2,4,6,8,10}
    };
    int size=res_sizes[p.scale];
    return p.root+12*p.octave+semitone[p.scale][degree%size]+12*(degree/size);
}
#include "ResMusic.h"
enum {ResPoly=12,ResProbe=128};
typedef struct {float x,y,c,s;} ResPole;
typedef struct {
    ResPole pole[3],ring;
    int active,age,wait,attack,life,color,release,mode,slot;
    float left,right,amp,filter,band;
    FXRamp wet;
} ResVoice;
typedef struct {
    ResVoice voices[ResPoly];
    float fast,bed,low,peak,bottom,power,bassPower,probe[ResProbe],lastPeak;
    int pos,quiet,age,ringing,step,at,accent,toAccent,degree,contour,hasNote,armed,grace;
    unsigned stroke,measure;
    int length;
    ResLine music;
    ResPatch pending;
    Pair bridge;
    int fading;
} ResLane;
typedef struct {
    ResLane lane[2];
    ResHarmony harmony;
    int route;
    ResPatch patch;
} ResState;

// Notes remember their send level through preset changes. A live fader
// move still rides sounding notes of the same mode, with a 10 ms ramp.
// Never multiply the whole tail by the next digit's level.
static void res_controls(ResState*r,ResPatch patch){
    if(r->route && r->patch.slot==patch.slot && r->patch.mode==patch.mode && r->patch.level!=patch.level){
        for(int j=0;j<2;j++){
            ResLane*q=r->lane+j;
            // A probe may span several callbacks. Keep its attack patch
            // intact, but let an explicit fader edit reach it before launch.
            if(((q->pos && q->armed) || q->grace) &&
               q->pending.slot==patch.slot && q->pending.mode==patch.mode)
                q->pending.level=patch.level;
            for(int i=0;i<ResPoly;i++){
                ResVoice*v=q->voices+i;
                if(!v->active || v->slot!=patch.slot || v->mode!=patch.mode)continue;
                // Waiting taps have not sounded yet. Do not postpone a
                // fade until their onset and leak a short burst on mute.
                fx_target(&v->wet,patch.level*.01f,v->wait>0);
            }
        }
    }
    r->patch=patch;
}

static inline float res_limit(float x){return x/(1.f+fabsf(x));}
static inline float res_unit(float x){return fminf(1.f,fmaxf(0.f,x));}
static inline float res_rotate(ResPole*p){
    float x=p->x*p->c-p->y*p->s;
    p->y=p->x*p->s+p->y*p->c;p->x=x;
    return p->y;
}
static inline ResPole res_pole(float freq,float time){
    float w=6.28318530718f*freq/SR;
    float damp=time>0?expf(-6.908f/(SR*time)):1.f;
    return (ResPole){1,0,cosf(w)*damp,sinf(w)*damp};
}
// Project the actual first 2.67 ms onto each resonator. The rectified
// part supplies a consistent impulse for noise, the signed part preserves
// phase and timbre. Velocity remains proportional to the drum.
static ResPole res_excitation(const ResLane*q,float freq,float t,float weight){
    // Do not pin out-of-band overtones to a fixed high whistle.
    if(freq>=22400.f)return (ResPole){0};
    weight*=res_unit((22400.f-freq)/4500.f);
    ResPole p=res_pole(freq,t);
    float energy=0;
    p.x=p.y=0;
    for(int n=0;n<ResProbe;n++){
        res_rotate(&p);
        p.x+=q->probe[n];
        energy+=fabsf(q->probe[n]);
    }
    float k=.72f/(energy+.0001f);
    p.x=weight*(.74f+fabsf(p.x)*k);
    p.y*=weight*k;
    return p;
}
static inline float res_envelope(const ResVoice*v){
    float a=res_unit((float)v->age/v->attack);
    float b=res_unit((float)(v->life-v->age)/v->release);
    return a*a*(3-2*a)*b*b*(3-2*b);
}
static inline float res_play(ResVoice*v){
    float x=res_rotate(v->pole)+res_rotate(v->pole+1)+res_rotate(v->pole+2);
    switch(v->color){
    case 1:x+=.37f*res_rotate(&v->ring);break;
    case 2:x=1.18f*res_limit(x*3.8f);break;
    case 3:x*=.42f+1.13f*res_rotate(&v->ring);break;
    case 4:
        v->filter+=v->band*(x-v->filter);
        x=1.42f*res_limit(v->filter*1.75f);break;
    }
    float sample=x*v->amp*res_envelope(v)*fx_next(&v->wet);
    if(++v->age>=v->life)v->active=0;
    return sample;
}
// Smooth the outgoing waveform to zero in 3 ms on voice stealing.
static ResVoice* res_alloc(ResLane*q){
    ResVoice*choice=q->voices;
    float best=1.e6f;
    for(int i=0;i<ResPoly;i++){
        ResVoice*v=q->voices+i;
        if(!v->active)return v;
        float score=v->amp*(1.f-res_unit((float)v->age/v->life));
        if(score<best){best=score;choice=v;}
    }
    if(!choice->wait){
        float x=res_play(choice),w=q->fading/144.f;
        q->bridge=(Pair){q->bridge.l*w+x*choice->left,q->bridge.r*w+x*choice->right};
        q->fading=144;
    }
    return choice;
}
static void res_note(ResLane*q,ResPatch p,int key,float amp,float pan,int wait,float bright){
    // Decay, partial ratios and weights, attack. Strings beat slowly,
    // while the bell and thumb piano have stiff tines.
    static const float shape[10][6]={
        {1.10f,5.39f,8.92f,.33f,.17f,.0012f}, {.84f,2,3,.38f,.10f,.004f},
        {2.48f,2.72f,4.15f,.54f,.34f,.002f}, {1.46f,2,3.01f,.43f,.23f,.002f},
        {1.36f,2,3,.24f,.08f,.009f}, {1.2f,1.008f,2,.53f,.21f,.01f},
        {.49f,2,4.02f,.31f,.19f,.001f}, {2.8f,1.006f,2.003f,.72f,.38f,.105f},
        {1.02f,2.01f,4.15f,.31f,.12f,.002f}, {.38f,2,3.99f,.39f,.25f,.002f}
    };
    const float*s=shape[p.mode];
    float freq=440.f*exp2f((key-69)/12.f);
    float t=s[0],a=(p.mode==7?1.f:.53f),b=.26f;
    ResVoice*v=res_alloc(q);
    *v=(ResVoice){.active=1,.attack=(int)(s[5]*SR),.life=(int)(t*SR),
        .release=480,.amp=amp,.left=sqrtf(1-pan),.right=sqrtf(1+pan),
        .color=p.color,.wait=wait,.mode=p.mode,.slot=p.slot,.band=.33f+.46f*res_unit((freq-1000.f)/7000.f)};
    fx_target(&v->wet,p.level*.01f,1);
    if(p.mode==5){
        v->attack=(int)fmaxf(480,q->toAccent-ResProbe);
        v->life=v->attack+2400;v->release=2400;
        t=v->life*16.f/SR;a=b=.85f;
    }else if(p.mode==7){
        t*=1.45f;v->release=SR/2;
    }
    if(v->life+wait>q->ringing)q->ringing=v->life+wait;
    // The register is an exact octave shift, not a new scale or a
    // playback-rate change. At sub-bass pitches transfer some energy
    // to audible harmonics rather than pushing the sub into the limiter.
    float sub=res_unit((53.f-freq)/31.f);
    float tilt=.72f+.64f*bright;
    float carrier=p.color==3 ? fminf(freq*1.4142f,22400.f-freq):0;
    float upper1=freq*s[1],upper2=freq*s[2];
    float mix1=s[3]*tilt,mix2=s[4]*tilt;
    if(sub>0 && p.mode==1){
        mix1+=.44f*sub;mix2+=.46f*sub;
        a+=.31f*sub;b+=.39f*sub;
    }
    if(carrier>0){
        mix1*=res_unit((22400.f-carrier-upper1)/2200.f);
        mix2*=res_unit((22400.f-carrier-upper2)/2200.f);
    }
    v->pole[0]=res_excitation(q,freq,t,1.f-.38f*sub);
    v->pole[1]=res_excitation(q,upper1,t*a,mix1);
    v->pole[2]=res_excitation(q,upper2,t*b,mix2);
    if(p.color==1){
        v->ring=res_excitation(q,2.133f*freq+37.f,t*.86f,1);
        v->pole[2]=res_excitation(q,3.821f*freq+71.f,t*.47f,.49f);
    }else if(p.color==3)v->ring=res_pole(carrier,0);
}

// The first lane to sound a chord owns the harmonic clock. This is
// shared across both parts. The other part may play a different
// number of beats or run at another speed without changing harmony early.
static int res_harmony(ResState*r,int lane,ResPatch p,int full){
    ResHarmony*h=&r->harmony;
    ResLane*lead=h->leader ? &r->lane[h->leader-1]:NULL;
    int key=res_signature(p);
    if(!lead || h->key!=key || lead->music.key!=key || lead->measure-h->stamp>2){
        if(!full)return 0; // A passing note cannot claim the chord clock.
        lead=r->lane+lane;
        *h=(ResHarmony){.leader=lane+1,.key=key,.start=lead->measure,.stamp=lead->measure};
    }
    if(h->stamp!=lead->measure){
        h->stamp=lead->measure;
        h->root=res_function(p,h->stamp-h->start,&lead->music);
    }
    return h->root;
}

// Convert a detected attack into a scale degree. At lower densities a
// group accent survives much more often than a quiet offbeat. The next
// interval is a function of articulation, position and the preceding hit.
static void res_strike(ResState*r,ResLane*q,const ResLane*other,ResPatch p,int lane){
    static const float gap[]={4,2,1,4.f/3};
    if(!p.density || !p.level || q->peak<.0035f)return;
    if(q->hasNote && q->age+96 < q->step*gap[p.division]*.92f)return;
    int size=res_sizes[p.scale],span=size*p.range;
    unsigned n=++q->stroke;
    unsigned h=n*0x9e3779b9u+(q->at+lane*71)*0x45d9f3bu;
    h^=h>>16;h*=0x7feb352du;h^=h>>15;
    float bright=res_unit(1.f-q->bottom/(q->peak+.00001f));
    if(p.mode==1)bright=1-res_unit(sqrtf(q->bassPower/(.000001f+q->power)));
    float weight=res_unit(q->peak/(.024f+q->lastPeak));
    int strong=q->accent==2 || (q->accent && weight>.78f) || q->peak>.47f;
    float chance=p.density*.01f;
    if(strong)chance+=chance*(1-chance)*.86f;
    else chance-=chance*(1-chance)*(.95f-.6f*weight);
    if(p.mode==1 && bright>.62f)return;
    if(p.mode==1 && bright>.48f)chance*=.32f;
    if((h&0xffff)/65536.f>=chance && !(q->at==0 && strong && p.density>=40 &&
        (p.mode!=1 || bright<.6f)))return;
    // Advance musical state only for a stroke that really passed the
    // density, gap and articulation tests. A rest creates no ghost note.
    ResLine*m=&q->music;
    int fresh=m->key!=res_signature(p);
    if(fresh)*m=(ResLine){.key=res_signature(p),.direction=1};
    int pos=q->length>0 ? q->at*256/q->length:0;
    int home=q->at==0 && q->accent==2;
    int prev=fresh?0:res_reflect(q->degree,span);
    int leap=bright>.68f?2:1;
    int degree=home?0:res_reflect(prev+(bright>.44f || !prev?leap:-leap),span);
    if(!home && strong && degree>size)degree%=size;
    int chord[3]={0};
    if(!home && (p.mode==0 || p.mode==2 || p.mode==5 || p.mode==6))
        degree=res_variation(m,pos,degree,size,span,p.mode==2);
    int base=48;
    float pan=(lane?.16f:-.16f)+((h>>16)/65536.f-.5f)*.41f;
    // Fixed per-articulation trims preserve the musician's velocity and
    // intentional rests. No AGC to pump over silences or between lanes.
    // Compensate the slower attack of the swell in its envelope instead.
    static const float trim[]={1.29f,1.f,1.12f,1.28f,1.29f,1.05f,1.59f,1.22f,1.64f,1.61f};
    float amp=(.144f*sqrtf(q->peak)+.126f*q->peak)*(.81f+.19f*weight)*(strong?1.f:.87f);
    amp*=trim[p.mode];
    switch(p.mode){
    case 0:base=60;break;
    case 1:
        base=36;pan=0;
        // Keep the kick grounded. An existing late pickup can walk a
        // single scale step towards the next downbeat.
        if(home)degree=0;
        else if(pos>=208 && !q->accent)degree=prev>=size-1 && span>size?size-1:1;
        else if(strong || (h&1))degree=size==5?3:4;
        else degree=res_reflect(degree,size);
        amp*=1.50f*(.48f+.52f*res_unit(q->peak/.24f));
        // A soft kick after a loud snare used to disappear. Lift only
        // distinct low-band attacks, never the source, silence or noise.
        float masked=res_unit((q->lastPeak-3.f*q->peak)*2.5f);
        amp*=1.f+.65f*masked*res_unit((.48f-bright)*3.f);
        for(int i=0;i<ResPoly;i++){
            ResVoice*v=q->voices+i;
            if(v->active && v->mode==1 && !v->wait && v->life-v->age>576){
                v->life=v->age+576;v->release=576;
            }
        }
        break;
    case 2:base=60;break;
    case 3:{
        int jump=size>5?2:1;
        if(home && !m->turn){degree=0;m->direction=1;}
        else{
            int next=prev+m->direction*jump;
            if(next>=span || next<0)m->direction=-m->direction;
            degree=res_reflect(next,span);
        }
        pan=.76f*(2.f*degree/(span-1)-1);break;
    }
    case 4:case 7:{
        int full=p.mode==7 || strong;
        int root=res_harmony(r,lane,p,full);
        // An upbeat can be the first hit of the new bar. Play its single
        // note from today's chord, not from the last sustained voicing.
        res_voicing(m,p,root,lane && other,chord);
        degree=chord[full?0:(bright>.5f?2:1)];
        amp*=p.mode==7?.66f:.83f;
        break;
    }
    case 5:amp*=1.72f;break;
    case 6:pan=(n&1)?.48f:-.48f;break;
    case 8:
        // A reply follows a completed phrase, even beyond the old
        // one-bar time-out. When the two drums hit together, harmonise
        // immediately instead of echoing an unrelated earlier note.
        degree%=size;
        if(other && other->hasNote && other->music.key==m->key){
            int history=res_ago(&other->music,1)->count || res_ago(&other->music,2)->count;
            if(history)degree=res_answer(&other->music,pos,degree,size,lane,m->turn);
            if(other->age<480){
                // Retain the answer's contour when the rhythms line up.
                // Resolve a near-unison to a consonant neighbouring tone.
                degree=res_pair_pitch(p,other->degree,degree,home || !history);
                amp*=.70f;
            }else if(!history){
                int motion=other->contour?other->contour:(lane?1:-1);
                degree=res_reflect(other->degree%size+motion,size);
            }
        }
        if(home && !lane)degree=0;
        if(lane)degree+=(p.range-1)*size;
        pan=lane?.39f:-.39f;break;
    case 9:degree=(h>>11)%span;amp*=1.59f;break;
    }
    res_remember(m,pos,degree,strong);
    q->contour=(degree>prev)-(degree<prev);
    q->age=0;q->hasNote=1;q->degree=degree;
    int key=base+res_key(p,degree);
    res_note(q,p,key,amp,pan,0,bright);
    if((p.mode==4 && strong) || p.mode==7){
        res_note(q,p,base+res_key(p,chord[1]),.68f*amp,-.49f,72,bright);
        res_note(q,p,base+res_key(p,chord[2]),.58f*amp,.49f,138,bright);
    }
    // The dotted taps and short cross-octave grains are a finite,
    // decaying response to this one stroke. They never feed the detector.
    if(p.mode==6 || p.mode==9){
        int dot=p.mode==6;
        for(int k=1;k<=3;k++){
            amp*=dot?.58f:.65f;
            int pitch=dot?key:base+res_key(p,(degree+size*k+(h>>(k*4))%3)%span);
            int wait=dot?3*k*q->step:(k*q->step)/2;
            res_note(q,p,pitch,amp,(k&1?-.72f:.72f)*(pan<0?-1:1),wait,bright);
        }
    }
}

// Clock is local to each deck. Read the actual group mask, including a
// changed bar length, instead of assuming that the bar is four beats.
static inline void res_clock(ResLane*q,int bar,int at,int unit,int mask,double step){
    if(bar<=0)bar=16;
    if(unit<=0)unit=4;
    at=at>=0 ? at%bar:0;
    int beat=at/unit;
    q->step=(int)fmin(144000.,fmax(1.,round(step)));
    if(!at){q->measure++;res_barline(&q->music);}
    q->length=bar;
    q->at=at;
    int head=!at || (!(at%unit) && beat<31 && (mask&(1<<beat)));
    q->accent=head?2:at%unit==0;
    int next=(beat+1)*unit;
    if(mask)while(next<bar && next/unit<31 && !(mask&(1<<(next/unit))))next+=unit;
    if(next>bar)next=bar;
    q->toAccent=(next-at)*q->step;
}
static inline void res_listen(ResState*r,ResLane*q,ResLane*other,Pair drum,int lane,ResPatch p,int on){
    float x=fabsf(drum.l)>fabsf(drum.r)?drum.l:drum.r;
    float absx=fabsf(x);
    q->low+=.031f*(x-q->low);
    q->fast=fmaxf(absx,q->fast*.994f);
    q->bed+=.00077f*(q->fast-q->bed);
    if(q->age<SR*60)q->age++;
    if(q->quiet>0)q->quiet--;
    if(q->toAccent>0)q->toAccent--;
    if(q->grace>0)q->grace--;
    // Keep listening when Z is up. Opening it in the tail of a cymbal
    // must not count the decaying signal as a second drum.
    if(!q->pos && !q->quiet && absx>.0035f+1.83f*q->bed){
        q->quiet=1320;
        q->peak=q->bottom=q->power=q->bassPower=0;
        q->armed=on || q->grace;
        if(on)q->pending=p;
        q->grace=0;
        q->pos=1;
    }
    if(q->pos){
        // A kick can start with a bright beater. Use its first 10.7 ms
        // for low-band discrimination, without slowing the other modes.
        if(q->pos<=ResProbe)q->probe[q->pos-1]=x;
        q->power+=x*x;q->bassPower+=q->low*q->low;
        q->peak=fmaxf(q->peak,absx);
        q->bottom=fmaxf(q->bottom,fabsf(q->low));
        if(q->pos++>=(q->armed && q->pending.mode==1?4*ResProbe:ResProbe)){
            q->pos=0;
            if(q->armed)res_strike(r,q,other,q->pending,lane);
            q->lastPeak=fmaxf(.78f*q->lastPeak,q->peak);
        }
    }
    if(q->fast<1.e-15f && q->bed<1.e-15f)q->bed=q->fast=q->low=0;
}
static inline Pair res_render(ResLane*q){
    Pair out={0};
    if(!q->ringing)return out;
    q->ringing--;
    if(q->fading){
        float w=q->fading--/144.f;
        out=(Pair){q->bridge.l*w,q->bridge.r*w};
    }
    for(int i=0;i<ResPoly;i++){
        ResVoice*v=q->voices+i;
        if(!v->active)continue;
        if(v->wait){v->wait--;continue;}
        float sample=res_play(v);
        out.l+=sample*v->left;out.r+=sample*v->right;
    }
    out.l=res_limit(out.l);out.r=res_limit(out.r);
    return out;
}
