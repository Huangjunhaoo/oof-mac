#pragma once
#include <mach/mach_time.h>

// One worker submits measured voice attacks. Only the output thread consumes
// the slots and touches the playing cursors. No audio callback waits or copies
// a clip. The sample-rate conversion and edge fades run on the submitter.
// A full bar can be queued ahead of playback while previous clips ring out.
enum { LiveVoices=8, LiveSlots=FreeSteps+LiveVoices, LiveSamples=18240, LiveHistory=65536 };
enum { LiveEmpty,LivePending,LivePlaying };
typedef struct {
    _Atomic int state;
    unsigned epoch;
    int64_t tick;
    int length,capacity;
    float *data;
} LiveSlot;
typedef struct { LiveSlot *slot; int pos,remaining; } LiveReader;

// Each visible square owns its active pass and one optional undo pass.
// A recording and fading readers can coexist. PCM is allocated lazily.
enum { DubGroupSize=4, DubPasses=2*DubGroupSize, DubVoices=64,
       DubSlots=(2*DubPasses+1)*FreeSteps+DubVoices+2,
       DubGroupMask=(1<<DubGroupSize)-1,DubActiveMask=(1<<DubPasses)-1,
       DubMaterialShift=DubPasses,DubVersionShift=DubMaterialShift+DubPasses,
       DubRestoreShift=DubVersionShift+2*DubPasses,DubPriorShift=DubRestoreShift+DubPasses,
       DubEditingShift=DubPriorShift+DubPasses,DubSerialShift=DubEditingShift+1 };
_Static_assert(DubGroupSize==4 && DubSerialShift<64,"Dub positions must fit the descriptor");
typedef struct {
    _Atomic int readers; // -1 being prepared, positive while pinned by render
    LiveSlot *clip;
    uint64_t token;
    int layer,phase,bar,group;
    unsigned run;
    float gain,color;
    int material;
    // Features of the original syllable, measured before normalisation.
    float body,edge,compact,power;
    float burst,sustain,bass,noise,tonal;
    int role;
} DubSlot;
// At most six sub-attacks per real onset. The selected plan lives and
// dies with this reader, so a knob change cannot retune a ringing voice.
enum { DubPieces=6,SpreadFrames=4096 };
// Each lane (percussion, sustained) owns its current delay and fading tail.
// The cooldown between eligible hits is at least 3936 samples.
enum { MaterialLong=3, MaterialSeconds=3 };
typedef struct { float mid[SpreadFrames],side[SpreadFrames]; } SpreadLine;
typedef struct {double x,y,cosine,sine;} SpreadOsc;
typedef struct {
    int kind,line,age,inputFrames;
    float chorusDepth,chorusSweep,vibratoDepth,doubleDepth;
    float left,right,dry,chorusGain,vibratoFrames;
    float endLeft,endRight,glideRate;
    float doubleDelay,doubleRate,doubleLeft,doubleRight;
    SpreadOsc chorus,vibrato;
} SpreadReader;
typedef struct {
    int start,length;
    float rate,sweep,gain;
} DubPiece;
typedef struct {
    DubSlot*slot; int pos,remaining,release,hold; float velocity;
    float dip,dipTarget;
    int ring; float ringStep;
    int fxMode,fxCount,fxIndex,fxReverse;
    SpreadReader spread;
    union {
        DubPiece piece[DubPieces];
        struct {
            unsigned seed;
            int hop,span,prior,current;
            float scan,pan;
        } grain;
    };
} DubReader;
#include "MaterialForm.h"
typedef struct {
    _Atomic int mix,solo,hits,slotLimit,paused;
    _Atomic int style,density,lastRole,variation,holding;
    _Atomic unsigned excluded,spreadControl;
    SpreadLine delays[4];
    int delayIndex[2];
    MaterialForm form;
    _Atomic uint64_t preview;
    uint64_t revision;
    float wet,monitor,prevL,prevR,slow,floor,top,previous;
    Bin bin;
    int frames,cooldown,ordinal,cursor[2],lastSlot;
    int age,patternStarted,olderSlot,longAge,lastLong;
    float typical;
} Material;
typedef struct { _Atomic uint64_t token; unsigned pass; } DubVersion;
typedef struct {
    uint64_t token;
    unsigned pass;
    int group,position,layer,clips,material;
} DubEdit;
typedef struct {
    // One atomic descriptor selects every layer's group, visible position,
    // kind and generation. A replacement never reorders the other layers.
    _Atomic uint64_t stack;
    DubVersion versions[DubPasses][3];
    uint64_t generation;
    DubEdit edit;
    _Atomic unsigned target,levels;
    FXRamp gain[2];
    _Atomic unsigned run;
    _Atomic int64_t origin;
    int count;
    DubReader voice[DubVoices];
    Material material;
    DubSlot slots[DubSlots];
} DubState;

typedef struct {
    _Atomic unsigned epoch,clockSeq;
    _Atomic int64_t tick;
    _Atomic double host,step;
    _Atomic int bar,level,hits,posting;
    double hostScale;
    unsigned rendering;
    float gain,target;
    LiveReader voice[LiveVoices];
    int count;
    LiveSlot slots[LiveSlots];
    float buffers[LiveSlots][LiveSamples];
    DubState dub;

    // Output reference for the mic analysis worker, never a recording file.
    _Atomic unsigned refSeq,refEpoch;
    _Atomic unsigned long long written;
    _Atomic double end;
    _Atomic float history[LiveHistory];
} LiveState;

static inline void dub_levels(DubState*b,int reset){
    unsigned levels=b->levels;
    for(int g=0;g<2;g++)fx_target(b->gain+g,((levels>>(g*8))&255)*.01f,reset);
}
static void live_init(LiveState *s){
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    s->hostScale=1e-9*timebase.numer/timebase.denom;
    for(int i=0;i<LiveSlots;i++){
        s->slots[i].data=s->buffers[i];
        s->slots[i].capacity=LiveSamples;
    }
    s->epoch=1;s->tick=-1;
    s->dub.levels=100u|(100u<<8);dub_levels(&s->dub,1);
    s->dub.material.mix=72;
    s->dub.material.style=1;s->dub.material.density=100;s->dub.material.lastRole=-1;
    s->dub.material.wet=.72f;s->dub.material.lastLong=-1;
}
static inline double live_host(const LiveState*s){
    // Output.c primes three 256-frame buffers at the renderer's 48 kHz.
    return mach_absolute_time()*s->hostScale+768./SR;
}
static LiveClock live_clock(const LiveState *s){
    LiveClock c;
    unsigned n;
    do{
        n=s->clockSeq;
        c=(LiveClock){s->host,s->step,s->tick,s->bar,s->epoch};
    }while((n&1) || n!=s->clockSeq);
    return c;
}
static void live_level(LiveState*s,int level){
    level=level<0?0:level>100?100:level;
    int prior=atomic_exchange(&s->level,level);
    if(prior && !level){atomic_fetch_add(&s->epoch,1u);s->hits=0;s->dub.material.preview=0;}
}
static void live_reset(LiveState*s){
    // The output device is stopped here. Never touch a slot being filled.
    atomic_fetch_add(&s->clockSeq,1u);
    atomic_fetch_add(&s->epoch,1u);
    s->host=0;s->step=0;s->tick=-1;s->bar=0;
    DubState *b=&s->dub;
    for(int i=0;i<b->count;i++)atomic_fetch_sub(&b->voice[i].slot->readers,1);
    b->count=0;b->origin=0;atomic_fetch_add(&b->run,1u);
    Material*m=&b->material;
    m->form=(MaterialForm){0};
    m->hits=0;m->preview=0;m->wet=.01f*m->mix;m->monitor=0;
    m->prevL=m->prevR=m->slow=m->floor=m->top=m->previous=0;
    dub_levels(b,1);
    m->bin=(Bin){0};m->frames=m->cooldown=m->ordinal=m->cursor[0]=m->cursor[1]=0;
    m->lastSlot=-1;
    m->olderSlot=-1;m->lastRole=-1;m->age=0;m->patternStarted=0;m->typical=0;
    m->longAge=0;m->lastLong=-1;m->holding=0;
    s->count=0;s->gain=s->target=0;s->hits=0;
    for(int i=0;i<LiveSlots;i++){
        LiveSlot *item=s->slots+i;
        if(item->state!=LiveEmpty)item->state=LiveEmpty;
    }
    atomic_fetch_add(&s->clockSeq,1u);
}
static inline float live_clean(float v){
    return isfinite(v)?fminf(1,fmaxf(-1,v)):0;
}
static void live_copy(LiveSlot *item,const float*x,int n,double rate){
    int length=(int)lround(n*(double)SR/rate);
    if(length>item->capacity)length=item->capacity;
    item->length=length;
    // Short windowed sinc for non-native input rates, including downsampling.
    const double pi=3.141592653589793,cut=fmin(1.,SR/rate);
    for(int j=0;j<length;j++){
        float sample;
        if(rate==SR)sample=live_clean(x[j]);
        else{
            double pos=j*rate/SR,sum=0,weight=0;
            int base=(int)pos;
            for(int k=base-7;k<=base+8;k++){
                if(k<0 || k>=n)continue;
                double a=pi*(pos-k),b=a*cut;
                double w=fabs(b)<1.e-9?1:sin(b)/b*(.5+.5*cos(a/8));
                sum+=w*live_clean(x[k]);weight+=w;
            }
            sample=live_clean((float)(sum/weight));
        }
        float g=fminf(1,fminf(j/48.f,(length-1-j)/240.f));
        item->data[j]=sample*g*g*(3-2*g);
    }
}
static int live_submit(LiveState*s,unsigned epoch,int64_t target,const float*x,int n,double rate){
    if(!x || n<16 || n>36480 || !isfinite(rate) || rate<8000 || rate>96000 ||
       n>ceil(.38*rate) || target<0 || !s->level || epoch!=s->epoch || target<=s->tick)return 0;
    // Briefly overlapping input workers during a device change cannot race.
    if(atomic_exchange(&s->posting,1))return 0;
    LiveSlot*empty=NULL;
    int accepted=0;
    for(int i=0;i<LiveSlots;i++){
        LiveSlot*item=s->slots+i;
        int state=item->state;
        if(state==LiveEmpty){if(!empty)empty=item;}
        else if(item->epoch==epoch && item->tick==target)goto done;
    }
    if(empty){
        live_copy(empty,x,n,rate);
        if(epoch==s->epoch && target>s->tick && s->level){
            empty->tick=target;empty->epoch=epoch;empty->state=LivePending;
            accepted=1;
        }
    }
done:
    s->posting=0;
    return accepted;
}
// On an epoch change release old readers quickly and discard queued events.
static void live_sync(LiveState*s,int bypass){
    unsigned epoch=s->epoch;
    if(epoch!=s->rendering || (bypass && s->count)){
        s->rendering=epoch;
        for(int i=0;i<s->count;i++){
            LiveReader*v=s->voice+i;
            if(bypass)v->slot->state=LiveEmpty;
            else if(v->remaining>192)v->remaining=192;
        }
        if(bypass)s->count=0;
        for(int i=0;i<LiveSlots;i++){
            LiveSlot*item=s->slots+i;
            if(item->state==LivePending && item->epoch!=epoch)item->state=LiveEmpty;
        }
    }
    s->target=bypass?0:s->level*.009f;
}
static void live_tick(LiveState*s,double host,double seconds,int bar,int changed,int advanced,int bypass){
    atomic_fetch_add(&s->clockSeq,1u);
    if(changed)atomic_fetch_add(&s->epoch,1u);
    int64_t now=s->tick+1;
    if(changed || advanced)s->dub.origin=now;
    s->tick=now;s->step=seconds;s->host=host;s->bar=bar;
    atomic_fetch_add(&s->clockSeq,1u);
    live_sync(s,bypass);
    int started=0;
    for(int i=0;i<LiveSlots;i++){
        LiveSlot*item=s->slots+i;
        if(item->state!=LivePending)continue;
        if(item->epoch!=s->rendering || item->tick<now){item->state=LiveEmpty;continue;}
        if(item->tick!=now)continue;
        if(!s->target || started || s->count==LiveVoices){item->state=LiveEmpty;continue;}
        item->state=LivePlaying;
        s->voice[s->count++]=(LiveReader){item,0,item->length};
        started=1;
        atomic_fetch_add(&s->hits,1);
    }
}
static inline float live_next(LiveState*s){
    s->gain+=(s->target-s->gain)*.008f;
    if(fabsf(s->target-s->gain)<1e-6f)s->gain=s->target;
    float y=0;
    for(int i=s->count-1;i>=0;i--){
        LiveReader*v=s->voice+i;
        float g=v->slot->epoch==s->rendering?1.f:(v->remaining-1)/192.f;
        y+=v->slot->data[v->pos++]*g;
        if(!--v->remaining){
            v->slot->state=LiveEmpty;
            *v=s->voice[--s->count];
        }
    }
    return y*s->gain;
}
// The ring's individual words are atomic. A worker can retry a torn snapshot
// without acquiring the audio thread or allowing a prior session to leak.
static void live_publish(LiveState*s,const float*l,const float*r,int n,double end,unsigned epoch){
    if(!s->level || epoch!=s->epoch)return;
    atomic_fetch_add(&s->refSeq,1u);
    unsigned long long count=s->refEpoch==epoch?s->written:0;
    for(int j=n>LiveHistory?n-LiveHistory:0;j<n;j++){
        atomic_store_explicit(&s->history[(count+j)%LiveHistory],(l[j]+r[j])*.5f,memory_order_relaxed);
    }
    s->written=count+n;s->end=end;s->refEpoch=epoch;
    atomic_fetch_add(&s->refSeq,1u);
}
static int live_reference(const LiveState*s,float*out,int cap,double*end){
    if(!out || !end || cap<1)return 0;
    if(cap>LiveHistory)cap=LiveHistory;
    for(int tries=0;tries<4;tries++){
        unsigned epoch=s->epoch,n=s->refSeq;
        if(n&1)continue;
        if(!s->level || s->refEpoch!=epoch)return 0;
        unsigned long long count=s->written;
        int len=count<(unsigned)cap?(int)count:cap;
        double stamp=s->end;
        for(int j=0;j<len;j++)
            out[j]=atomic_load_explicit(&s->history[(count-len+j)%LiveHistory],memory_order_relaxed);
        atomic_thread_fence(memory_order_acquire);
        if(n==s->refSeq && epoch==s->epoch && s->level){*end=stamp;return len;}
    }
    return 0;
}

#include "DubSlots.h"
static int dub_submit(LiveState*s,unsigned epoch,int64_t target,const float*x,int n,double rate,unsigned pass,int level,int importedBar){
    if(!x || n<16 || n>34560 || !isfinite(rate) || rate<8000 || rate>96000 ||
       n>ceil(.36*rate) || target<0 || (!importedBar && !s->level) || level<1 || level>100)return 0;
    if(atomic_exchange(&s->posting,1))return 0;
    int ok=0;
    DubState*b=&s->dub;
    uint64_t stack=b->stack;
    int layer=dub_layer(b,stack,pass);
    LiveClock c=live_clock(s);
    int phase;
    if(importedBar){
        if(importedBar<1 || importedBar>FreeSteps || target>=importedBar)goto done;
        phase=(int)target;
        epoch=c.epoch;
        if(c.tick>=0 && c.bar>0){
            int64_t nextBar=c.tick-(c.tick-b->origin)%c.bar+c.bar;
            target=nextBar+phase*c.bar/importedBar;
        }
        c.bar=importedBar;
    }else{
        if(epoch!=c.epoch || c.bar<1 || c.bar>FreeSteps || target<=c.tick)goto done;
        phase=(int)((target-b->origin)%c.bar);
    }
    if(layer==DubPasses || phase<0)goto done;
    DubSlot*slot=dub_claim(b,stack,layer,phase,c.bar,NULL);
    if(!slot)goto done;
    if(!dub_copy(slot,x,n,rate))goto unlock;
    if(b->edit.pass){
        // Selected takes cannot erase a layer with silent or invalid PCM.
        // Legacy timed passes also support deliberately silent markers.
        float peak=0;
        for(int i=0;i<slot->clip->length;i++)peak=fmaxf(peak,fabsf(slot->clip->data[i]));
        if(peak<.0012f)goto unlock;
    }
    if(stack==b->stack && (importedBar || (s->epoch==epoch && s->level && target>s->tick))){
        slot->clip->tick=target;slot->clip->epoch=epoch;
        slot->phase=phase;slot->bar=c.bar;slot->layer=layer;slot->material=0;
        slot->gain=.009f*level;slot->run=b->run;
        ok=dub_publish(b,slot,stack,pass);
    }
unlock:
    atomic_store(&slot->readers,0);
done:
    s->posting=0;
    return ok;
}
static void dub_sync(DubState*b,int bypass){
    dub_levels(b,0);
    uint64_t stack=b->stack;
    for(int i=0;i<b->count;i++){
        DubReader*r=b->voice+i;
        if(bypass)atomic_fetch_sub(&r->slot->readers,1);
        else if(!dub_valid(b,r->slot,stack)){
            r->release=1;
            if(r->remaining>192)r->remaining=192;
        }
    }
    if(bypass)b->count=0;
}
static void dub_tick(LiveState*s,int bar,int bypass){
    DubState*b=&s->dub;
    uint64_t stack=b->stack;
    if(!dub_size(stack) || bypass)return;
    int64_t now=s->tick;
    int phase=(int)((now-b->origin)%bar);
    unsigned played=0;
    for(int i=0;i<DubSlots && b->count<DubVoices;i++){
        DubSlot*v=b->slots+i;
        int refs=v->readers;
        if(refs<0 || !atomic_compare_exchange_strong(&v->readers,&refs,refs+1))continue;
        // A changed meter may merge two positions. Keep only one per layer.
        if(!v->material && dub_valid(b,v,stack) && !(played&(1u<<v->layer)) &&
           (v->run!=b->run || now>=v->clip->tick) && dub_phase(v,bar)==phase){
            played|=1u<<v->layer;
            b->voice[b->count++]=(DubReader){.slot=v,.remaining=v->clip->length,.velocity=1};
            if(v->clip->tick==now && v->clip->epoch==s->epoch && s->level)atomic_fetch_add(&s->hits,1);
        }else atomic_fetch_sub(&v->readers,1);
    }
}
#include "MaterialFX.h"
#include "MaterialSpread.h"
static inline float dub_next(DubState*b,float*side){
    float y=0,width=0;
    for(int j=b->count-1;j>=0;j--){
        DubReader*r=b->voice+j;
        float g=r->release?(r->remaining-1)/192.f:1.f;
        // A later undo or density cut multiplies the current tail gain.
        if(r->ring)g*=material_fx_fade(--r->ring*r->ringStep);
        if(r->hold){
            // Fade the last 12 ms of a sustained voice, including delayed
            // samples. A separate counter keeps an undo fade continuous.
            if(--r->hold<576)g*=material_fx_fade(r->hold*(1.f/576));
            // 3 ms attack, 75 ms recovery. Scale both stereo channels together.
            r->dip+=(r->dipTarget-r->dip)*(1.f/144);
            r->dipTarget*=1.f-1.f/3600;
            if(r->dipTarget<1.e-6f)r->dipTarget=0;
            if(r->dip<1.e-6f && !r->dipTarget)r->dip=0;
            g*=1-r->dip;
        }
        float mix=r->slot->material?b->material.wet:1.f;
        // Group gain follows selection, so a mute cannot reassign notes.
        mix*=b->gain[r->slot->group].value;
        float spread=0,level=g*mix*r->velocity*r->slot->gain;
        float sample=r->spread.kind ? material_spread_next(&b->material,r,&spread)
                                    : material_fx_sample(r,&spread);
        y+=level*sample;
        width+=level*spread;
        if(!--r->remaining){
            atomic_fetch_sub(&r->slot->readers,1);
            *r=b->voice[--b->count];
        }
    }
    *side=width;
    return y;
}
