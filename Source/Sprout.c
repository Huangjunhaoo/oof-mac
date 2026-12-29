#include "Sprout.h"
#include "Freeze.h"
#include "Glue.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "PhraseTypes.h"
#include "Stretch.h"
#include "Focus.h"
#include "GridReader.h"
#include "StereoRoom.h"
#include "FXBus.h"
#include "Echo.h"
#include "Space.h"
#define SR 48000
#include "Resonate.h"
#define MAXS 2048
#define JOIN 88
#include "Live.h"
#include "Audition.h"
static inline float return_level(float dry,float wet);
#include "Unison.h"
#include "Timbre.h"
static inline float safe(float x);
#include "DJFilter.h"
#include "DeBoom.h"
#include "DeckEQ.h"
#include "Scratch.h"
// Each clip points only into its own immutable copy of the imported audio.
typedef struct {float *l,*r;double rate;int len;float rms,peak,weight;int audible,trail,decay;AttackMap map;float color;Timbre timbre;float rise,fillBass,fillAir;} Clip;
typedef struct {Clip *c;double pos,rate;int left,age,delay,fade;float gain;} Voice;
typedef struct {int clip,age,span,delay,reverse,twice,release,thin,tail,copies,near,gap,entry;float gain,attackTrim,damp;double speed;Warp warp;} Reader;
typedef struct {float *samples;int frames;_Atomic int busy;} Take;
// Keep 23 for source dynamics, 24...30 for interactive jazz.
// Four 11/8 measures occupy 88 cells. External profiles still cap at 64.
enum { SourceAccent=23, StyleSlots=55, StyleCells=4*22 };
typedef struct {int n,period;float late[StyleCells],gain[StyleCells],tint[StyleCells];} Profile;
static inline int profile_slot(int id){
    return (id>0 && id<SourceAccent) || (id>JazzAlice && id<StyleSlots);
}
typedef struct {
    int slot;
    float level[BarSteps],natural[MAXS];
} Accent;
// Single render writer. The reader never blocks the callback and can
// look back across bar/tempo changes even if a device queues many buffers.
enum { CursorSlots=512 };
typedef struct {
    _Atomic uint64_t serial,plan,accentPhase,seed;
    _Atomic int64_t frame,nextBarFrame;
    _Atomic double stepFrames,frameOffset;
    _Atomic int ticks,borrowed;
    _Atomic int64_t gridTick;
    _Atomic int pulse,clip,signature,bar,cycle,position,count,origin,barOffset,prior,source,turn,turnStep,turnLength,unisonStep,unisonBar;
    _Atomic int thin,fillStage,fillLeft;
    _Atomic unsigned unisonToken,styleMeasure;
} CursorSlot;
typedef struct {uint64_t last;unsigned motif,roles,lap;int valid,length,remaining,answer,editable;} LoopForm;
enum { ListenSteps=5*BarSteps };
typedef struct {float power,low,high;} PlayedStep;
// Keep compressed motifs, not sixteen bars of PCM or per-hit history.
// The short prediction ring below retains its original five-bar horizon.
enum { ThemeBars=16, ThemeWidth=7 };
typedef struct {
    int start,width;
    float strength,tap[ThemeWidth];
} DrumTheme;
typedef struct {
    PlayedStep ring[ListenSteps],pending;
    unsigned char measureStart[ListenSteps]; int nextStart;
    unsigned clock, lastQuote;
    DrumTheme themes[ThemeBars];
    unsigned themeHead,themeCount;
    int64_t edge;
    int ticks,finished,position;
    int head,size,period,bar,group,prior;
    int nextPeriod,nextBar,nextGroup,nextReset;
    float last;
} DrumHistory;
typedef struct {
    int64_t start;
    unsigned index;
    int period,previous,position,source;
} DeckReturn;
struct DSP {
    _Atomic uint64_t performance;
    LoopForm form;
    DrumHistory heard;
    Scratch scratch;
    _Atomic unsigned djControl;
    DJFilter dj;
    DeckEQ eq;
    int64_t rendered;
    _Atomic uint64_t cursorSerial;
    CursorSlot cursors[CursorSlots];
    _Atomic int requestedOrigin,activeOrigin;
    // 0 tempo x10, 1..4 macros, 5 level, 6 lock, 7 scatter, 8 seed,
    // 9 transport, 10 source, 11 free tails, 12 steps, 13 compare.
    // 14 E send, 15 performance profile, 16 echo meter,
    // 17 room opening, 18 scatter double, 19 D send, 20 reverb meter.
    // 21 F press, 22-23 cuts stage/meter, 24/25 Onward-only echo/reverb.
    // 26 S held, 27 thin depth, 28 G command (toggle/clear), 29 status,
    // 30 steps left, 31 meter, 32 planned fill cells, 33 played cells.
    // 34 independent V press, 35-36 stage and level, 37-38 retired,
    // 39 pitch in tenths of a semitone, 40 linked tape playback, 41 Glitch presses since reset.
    // 42 C scatter model, 43 reserved for old sessions
    // 44..47 applied and queued metre, capture length, performed onsets.
    // 67..111 shared Onward panel. 112 master room.
    DSP *partner;  // Borrowed while the device is running.
    _Atomic int trackPercent,pitchLinked,meterLinked;
    float trackLevel,trackTarget,trackDelta;
    int trackRamp,drivesMaterial;
    double stepFrames;
    _Atomic int requestedTicks,holdTicks;
    DeckReturn home;
    int ticks;
    int64_t gridTick;
    LiveState live;
    AuditionBus audition;
    DuoBus duo;
    struct PhraseLoop *loop;
    int loopFade;
    Pair loopLast,loopFrom;
    int sourceSteps,sourceBar,sourceUnit,groupMask,printTempo;
    int meterBook[64],patternTake;
    _Atomic uint64_t pendingPlan,activePlan;
    _Atomic int patternIndex,sourceOffset;
    float groupGain,groupTarget;
    int cookBars,cookCount,cookHits,freeFrames,reference10;
    float *speech,voiceGain;
    Clip syllable[CookMax];
    float position[CookMax],velocity[CookMax];
    _Atomic unsigned panelSequence;
    unsigned appliedPanel; // audio thread only, odd means reset
    _Atomic int v[ControlLast+1];
    _Atomic int trackMask;
    int firstRoute,awaitOnwardInput;
    int lastRoute[RouteLast-RouteThin+1],routeFade;
    Pair routeOffset,routeLast;
    FXBus fx;
    StereoRoom master;
    SproutGlue *glue; _Atomic float glueTarget;
    Phrase phrase;
    FillPalette palette;
    int lastFill,plainSteps; // last two-lane lead and G-free steps, audio thread only
    _Atomic unsigned fillPreview;
    Freeze *hold; int waitingEcho,waitingRoom;
    _Atomic uint64_t spacePress[2],echoPress[2];
    _Atomic uint64_t resPress,resCurrent;
    ResState resonance;
    EchoPatch queuedEcho;
    SpacePatch queuedSpace;
    // Isolate the histories too. Neither a throw nor its look-back
    // should pick up a new drum when the user targets only the Onward layer.
    Echo capturedEcho; Space capturedSpace;
    Echo echo;Space space;Profile groove[StyleSlots];
    Accent accent;
    _Atomic uint64_t accentBar;
    _Atomic int accentPrior;
    _Atomic unsigned styleMeasure;
    Clip s[MAXS]; int count,active[MAXS],nactive,light[MAXS],nlight;
    // Immutable once loaded. The shuffle and C share the ranking of dense rolls.
    unsigned char morphRole[MAXS];
    unsigned idx,head,localBars; double frames;Voice voices[16];
    Reader current,previous;int joining,repeatWait,rollLeft;
    float level,pitchRatio;
    Focus focus;
    _Atomic int focusEnabled;
    // Recent dry frames provide a bounded de-click tail when a stretcher
    // has consumed the end of a slice. No look-ahead or block latency.
    float seam[4096][2];
    unsigned written;
    int splice,spliceLeft,spliceIn,continuation,priorSource;
    float spliceDuck;
    float settleL,settleR;
    int settle;
    Take take[3];_Atomic int ready;
    int writing,captureSteps,barPos,capacity,prepared;
};
#include "DubArchive.h"
LiveClock sprout_live_clock(DSP*d){return d?live_clock(&d->live):(LiveClock){.tick=-1};}
void sprout_unison_publish(DSP*d,Unison*u){
    if(!d){sprout_unison_free(u);return;}
    if(!u)u=sprout_unison_new(1);
    if(!u)return;
    duo_kits(u);
    sprout_unison_free(atomic_exchange(&d->duo.retired,NULL));
    sprout_unison_free(atomic_exchange(&d->duo.pending,u));
}
void sprout_unison_follow(DSP*d,int amount){
    if(d)d->duo.follow=amount<0?0:amount>100?100:amount;
}
void sprout_unison_mode(DSP*d,int mode){
    if(!d)return;
    unsigned value=mode<0||mode>2?0u:(unsigned)(mode+1);
    unsigned old=d->duo.command,next;
    do{
        if((old&3u)==value)return;
        next=(old&~3u)|value;
        if(value && !(old&3u))next+=4;
    }while(!atomic_compare_exchange_weak(&d->duo.command,&old,next));
}
unsigned sprout_unison_token(DSP*d){return d?d->duo.command>>2:0;}
int sprout_unison_waiting(DSP*d){return d&&d->duo.pending!=NULL;}
int sprout_unison_hits(DSP*d){return d?d->duo.hits:0;}
double sprout_unison_phase(DSP*d,double host){
    if(!d||!isfinite(host))return 0;
    LiveState*s=&d->live;
    LiveClock c;int64_t origin;unsigned seq;
    do{seq=s->clockSeq;c=live_clock(s);origin=s->dub.origin;}while((seq&1)||seq!=s->clockSeq);
    if(c.tick<0||c.bar<1||!(c.stepSeconds>0))return 0;
    double pos=(double)(c.tick-origin)+(host-c.host)/c.stepSeconds;
    return pos-floor(pos/c.bar)*c.bar;
}
void sprout_live_level(DSP*d,int percent){if(d)live_level(&d->live,percent);}
int sprout_live_push(DSP*d,unsigned epoch,int64_t tick,const float*mono,int n,double rate){
    return d?live_submit(&d->live,epoch,tick,mono,n,rate):0;
}
int sprout_live_hits(DSP*d){return d?d->live.hits:0;}
int sprout_dub_push(DSP*d,unsigned epoch,int64_t tick,const float*mono,int n,double rate,unsigned pass,int level){
    return d?dub_submit(&d->live,epoch,tick,mono,n,rate,pass,level,0):0;
}
int sprout_dub_file(DSP*d,int phase,int bar,const float*mono,int n,unsigned pass,int level){
    return d && bar>0?dub_submit(&d->live,0,phase,mono,n,SR,pass,level,bar):0;
}
void sprout_dub_move(DSP*from,DSP*to){
    if(!from || !to || from==to || !dub_depth(&from->live.dub) || dub_depth(&to->live.dub))return;
    // Both audio devices and capture workers have stopped. Release readers,
    // then transfer clip ownership without copying or reallocating samples.
    live_reset(&from->live);live_reset(&to->live);
    DubState empty;
    memcpy(&empty,&to->live.dub,sizeof empty);
    memcpy(&to->live.dub,&from->live.dub,sizeof empty);
    memcpy(&from->live.dub,&empty,sizeof empty);
    from->ready=-1;to->ready=-1;
}
int sprout_dub_layers(DSP*d){return d?dub_depth(&d->live.dub):0;}
void sprout_dub_target(DSP*d,int group){
    if(d && (unsigned)group<2)d->live.dub.target=group;
}
int sprout_dub_group_layers(DSP*d,int group){
    return d && (unsigned)group<2?dub_group_count(d->live.dub.stack,group):0;
}
int sprout_dub_last_group(DSP*d){
    uint64_t h=d?d->live.dub.stack:0;
    int layer=d?dub_last(&d->live.dub,h):-1;
    return layer>=0?dub_group(layer):-1;
}
int sprout_dub_begin(DSP*d,unsigned pass,int group,int slot){
    return d?dub_begin(&d->live,pass,group,slot):0;
}
int sprout_dub_finish(DSP*d,unsigned pass,int commit){
    return d?dub_finish(&d->live,pass,commit):0;
}
int sprout_dub_mask(DSP*d,int group){
    return d && (unsigned)group<2?(int)dub_positions(d->live.dub.stack,group):0;
}
DubPreview*sprout_dub_preview(DSP*d,int group,int slot){
    return d?audition_snapshot(&d->live.dub,group,slot):NULL;
}
void sprout_preview_publish(DSP*d,DubPreview*p){
    if(d)audition_publish(&d->audition,p);
    else sprout_preview_free(p);
}
int sprout_dub_last_slot(DSP*d){
    uint64_t h=d?d->live.dub.stack:0;
    int layer=d?dub_last(&d->live.dub,h):-1;
    return layer>=0?dub_position(layer):-1;
}
int sprout_dub_can_restore(DSP*d){
    if(!d)return 0;
    DubState*b=&d->live.dub;
    uint64_t h=b->stack;
    int last=dub_last(b,h);
    return last>=0 && (dub_backups(h)&(1u<<last));
}
int sprout_dub_restore_mask(DSP*d,int group){
    if(!d || (unsigned)group>=2)return 0;
    return (dub_backups(d->live.dub.stack)>>(group*DubGroupSize))&DubGroupMask;
}
int sprout_dub_undo_slot(DSP*d,int group,int slot){
    if(!d || (unsigned)group>=2 || (unsigned)slot>=DubGroupSize)return 0;
    DubState*b=&d->live.dub;
    return dub_undo_at(b,b->stack,group*DubGroupSize+slot);
}
void sprout_dub_levels(DSP*d,int mainPercent,int detailPercent){
    if(!d)return;
    unsigned main=mainPercent<0?0:mainPercent>100?100:mainPercent;
    unsigned detail=detailPercent<0?0:detailPercent>100?100:detailPercent;
    d->live.dub.levels=main|(detail<<8);
}
void sprout_dub_undo(DSP*d){if(d)dub_pop(&d->live.dub,0);}
void sprout_dub_clear(DSP*d){if(d)dub_pop(&d->live.dub,1);}
int sprout_live_reference(DSP*d,float*out,int cap,double*end){
    return d?live_reference(&d->live,out,cap,end):0;
}
#include "Meter.h"
#include "DeckReturn.h"
#include "PhraseLoop.h"
#include "Cursor.h"
#include "Phrase.h"
static uint32_t mix(uint32_t);
static double rnd(uint32_t,int);
#include "Fill.h"
static const int initialPedal[]={
    32,50,0,0,125,8,0,80,-42,56,2,64,64,64,1,64,0,2,0,1,1,1,0,120,0,-6,0,1,
    0,0,0,64,0,0,0,0,0,0,0,0,64,1,0,0,0
};
_Static_assert(sizeof initialPedal / sizeof initialPedal[0]==PedalSlots,"Onward control count");
int sprout_pedal_default(int i){return (unsigned)i<PedalSlots?initialPedal[i]:0;}
// One UI writer. A concurrent callback keeps its preceding complete preset
// for one buffer rather than waiting or combining two different presets.
void sprout_pedal(DSP*d,const int*values,int count){
    if(!d||!values||count!=PedalSlots)return;
    atomic_fetch_add(&d->panelSequence,1u);
    for(int i=0;i<PedalSlots;i++)d->v[PedalKey+i]=values[i];
    atomic_fetch_add(&d->panelSequence,1u);
}
DSP *sprout_new(void){
    pthread_once(&gridOnce,grid_init);
    DSP *d=calloc(1,sizeof(DSP));
    if(d && !(d->loop=calloc(1,sizeof(PhraseLoop)))){free(d);return NULL;}
    if(d){d->glue=glue_create();d->hold=freeze_new();d->v[22]=cuts_stage(d->hold);d->v[35]=freeze_stage(d->hold);d->performance=731;d->v[9]=d->v[10]=-1;d->ready=-1;d->writing=-1;
        d->v[31]=d->sourceBar=16;d->phrase.beats=d->phrase.unit=4;d->groupGain=d->groupTarget=1;
        eq_init(&d->eq);
        d->djControl=dj_pack(0,0,DJNeutralQ);
        dj_target(&d->dj,d->djControl,0,1);
        d->trackPercent=100;d->trackLevel=d->trackTarget=1;
        d->ticks=d->requestedTicks=DeckNormalTicks;
        d->pitchLinked=1;d->meterLinked=0;
        for(int i=FXLow;i<=ControlLast;i++)d->v[i]=sprout_fx_default(i);
        d->resCurrent=res_pack(res_patch(d->v));
        d->trackMask=RouteA;d->firstRoute=1;
        fx_controls(&d->fx,d->v,1);
        live_init(&d->live);d->duo.follow=100;d->duo.mode=-1;d->duo.first=1;
        sprout_pedal(d,initialPedal,PedalSlots);
        d->previous.clip=d->current.clip=-1;}
    return d;
}
int sprout_room(DSP*d,const RoomIR*ir){
    if(!d||!ir)return 0;
    Room*r=room_create(ir);
    if(!r)return 0;
    Room*wet=room_create(ir);
    if(!wet){room_dispose(r);return 0;}
    room_dispose(d->space.room);d->space.room=r;
    room_dispose(d->capturedSpace.room);d->capturedSpace.room=wet;
    return 1;
}
// The printed loop already passed through the output knee. Protect
// all other sources as usual, including the print when being remixed.
void sprout_print_tempo(DSP*d,int bpm10){if(d && !d->sourceSteps)d->printTempo=bpm10;}
void sprout_free(DSP*d){
    if(!d)return;
    for(int i=0;i<d->count;i++)free(d->s[i].l);
    for(int i=0;i<3;i++)free(d->take[i].samples);
    room_dispose(d->space.room);
    room_dispose(d->capturedSpace.room);freeze_free(d->hold);glue_destroy(d->glue);
    duo_dispose(&d->duo);loop_dispose(d->loop);
    audition_reset(&d->audition);
    free(d->speech);
    for(int i=0;i<DubSlots;i++)free(d->live.dub.slots[i].clip);
    free(d);
}
int sprout_focus_analyze(DSP*d,const float*l,const float*r,int n,double sr){
    if(!d)return 0;
    d->focus=focus_profile(l,r,n,sr);
    d->focusEnabled=d->focus.band!=0;
    return d->focus.band;
}
void sprout_focus_enable(DSP*d,int enabled){if(d)d->focusEnabled=enabled!=0;}
int sprout_add(DSP*d,const float*l,const float*r,int n,double hz,int unused){
    (void)unused;
    if(n<16||d->count>=MAXS||hz<1)return 0;
    float*p=malloc(sizeof(float)*2*n);if(!p)return 0;
    float peak=0;double sum=0;
    for(int i=0;i<n;i++){
        p[i]=isfinite(l[i])?l[i]:0;p[i+n]=isfinite(r[i])?r[i]:0;
        float a=fmaxf(fabsf(p[i]),fabsf(p[i+n]));
        peak=fmaxf(peak,a);sum+=a*a;
    }
    d->s[d->count++]=(Clip){p,p+n,hz/SR,n,sqrt(sum/n),peak,0,0,0,0,{0},0,{0},0,0,0};
    return 1;
}
static int install_profile(DSP*d,int slot,int n,const float*late,const float*gain){
    if(!d||!profile_slot(slot)||n<1||n>StyleCells||!late||!gain)return 0;
    Profile next={.n=n};Profile*a=&next;
    for(int i=0;i<n;i++){
        if(!isfinite(gain[i])||!isfinite(late[i]))return 0;
        a->late[i]=fminf(.085f,fmaxf(0,late[i]));
        a->gain[i]=gain[i]==0 ? 0:fminf(1.9f,fmaxf(.4f,gain[i]));
    }
    d->groove[slot]=next;return 1;
}
int sprout_profile(DSP*d,int slot,int n,const float*late,const float*gain){
    return n<=64 && install_profile(d,slot,n,late,gain);
}
int sprout_style(DSP*d,int slot,int period,int n,const float*late,const float*gain,const float*tint){
    if(!tint || (period!=10 && period!=12 && period!=14 && period!=16 && period!=22) || n!=4*period)return 0;
    for(int i=0;i<n;i++)if(!isfinite(tint[i]))return 0;
    if(!install_profile(d,slot,n,late,gain))return 0;
    Profile*a=d->groove+slot;
    a->period=period;
    for(int i=0;i<n;i++){
        a->late[i]=fminf(.235f,fmaxf(0,late[i]));
        a->tint[i]=fminf(.24f,fmaxf(-.24f,tint[i]));
    }
    return 1;
}
// A key pressed and released between callbacks still produces one send.
// E and D have distinct atomic press edges and distinct hold states.
enum { Down=1, Edge=2 };
static int momentary(int key){return key==14||key==19||key==21||key==24||key==25||key==34||key==ResonateGate;}
uint64_t sprout_performance(DSP*d){return d->performance;}
void sprout_set_performance(DSP*d,uint64_t value){d->performance=value&PerformanceMask;}
// A digit may change nine controls at once. Only publish the complete
// patch, so an attack cannot hear the previous octave with the new gain.
void sprout_resonate_preset(DSP*d,int slot,const int*values,int count){
    static const int keys[]={FXResMode,FXResRoot,FXResScale,FXResDensity,FXResRange,
                             FXResDivision,FXResColor,FXResLevel,FXResOctave};
    if(!d || !values || slot<0 || slot>9 || count!=sizeof keys/sizeof *keys)return;
    for(int i=0;i<count;i++){
        FXRange r=fxRanges[keys[i]-FXLow];
        if(values[i]<r.lo || values[i]>r.hi)return;
    }
    for(int i=0;i<count;i++)d->v[keys[i]]=values[i];
    ResPatch patch=res_patch(d->v);
    patch.slot=slot;
    d->resCurrent=res_pack(patch);
}
void sprout_set(DSP*d,int key,int val){
    if(key==8){sprout_set_performance(d,(unsigned)val);return;}
    if((key>=RouteThin && key<=RouteLast) || key==RouteResonate){
        d->v[key]=val>=RouteA && val<=RouteBoth ? val:RouteBoth;
        return;
    }
    if(key>=FXLow && key<=ControlLast && key!=ResonateGate){
        FXRange r=fxRanges[key-FXLow];
        d->v[key]=val<r.lo?r.lo:val>r.hi?r.hi:val;
        if((key>=FXResMode && key<=FXResLevel) || key==FXResOctave){
            ResPatch patch=res_patch(d->v);
            patch.slot=res_unpack(d->resCurrent).slot;
            d->resCurrent=res_pack(patch);
        }
        return;
    }
    if(key==CookSource){d->v[CookSource]=d->speech && val>=1 && val<=2 ? val:0;return;}
    if(momentary(key)){
        if(val && key==ResonateGate)d->resPress=d->resCurrent;
        if(val && (key==14 || key==24))d->echoPress[key==24]=echo_pack(echo_patch(d->v));
        if(val && (key==19 || key==25))d->spacePress[key==25]=space_pack(space_patch(d->v));
        if(val)atomic_store(&d->v[key],Down|Edge);
        else atomic_fetch_and(&d->v[key],Edge);
        return;
    }
    if(key>=PedalKey && key<RoomKey){
        if(d->v[key]!=val){
            atomic_fetch_add(&d->panelSequence,1u);
            d->v[key]=val;
            atomic_fetch_add(&d->panelSequence,1u);
        }
        return;
    }
    if((key>=0&&key<=15)||key==26||key==31||(key>=39&&key<=40)||key==42||key==43||key==RoomKey)d->v[key]=val;
    // Preserve a fast double-tap even between two audio callbacks.
    if(key==28){
        if(val==1)atomic_fetch_xor(&d->v[28],1);
        else d->v[28]=val==2?2:0;
    }
    if(key==13&&val){d->v[ResonateGate]=0;d->v[14]=0;d->v[19]=0;d->v[21]=0;d->v[24]=0;d->v[25]=0;d->v[26]=0;d->v[28]=2;d->v[34]=0;}
}
int sprout_get(DSP*d,int key){
    if(key==8)return (int)(unsigned)d->performance;
    if(key<0||key>ControlLast)return 0;
    int value=d->v[key];
    return momentary(key) ? value&Down : value;
}
// Precompute both limits off the audio thread. Short joins and S use
// the original tight envelope. For jumps and rests follow a slower
// envelope over a whole bass cycle so a trough is not a new drum. A new
// attack, including a quiet high-frequency one, terminates the available
// release. Never read past a file boundary or include the next attack.
static int decay_prefix(const Clip*c,const Clip*next,int rest){
    if(c->len<384 || next->len<384)return 0;
    int start=c->len-(rest && c->len>=768?768:384);
    Bin bed={0};
    float l=c->l[start],r=c->r[start];
    for(int j=start;j<c->len;j++)bin_audio(&bed,c->l[j],c->r[j],&l,&r);
    if(bed.peak<.0025f)return 0;
    int end=0;
    for(;end+BinFrames<=next->len && end<(rest?5376:2880);end+=BinFrames){
        Bin b={0};
        for(int j=end;j<end+BinFrames;j++)bin_audio(&b,next->l[j],next->r[j],&l,&r);
        if(b.peak>1.30f*bed.peak+.0002f || b.edge>1.65f*bed.edge+.0004f)break;
        bed.peak=fmaxf(b.peak,bed.peak*(rest?.945f:.89f));
        bed.edge=fmaxf(b.edge,bed.edge*(rest?.94f:.87f));
    }
    return end>2*BinFrames ? end-2*BinFrames:0;
}
// A sustained roll can saturate the ordinary anchor detector on every
// sixteenth. Rank only dense source bars short on quiet donors. Leave the
// beat starts and the strongest third of their subdivisions alone. Ties
// are editable, so a flat recording still has somewhere to go.
enum { MorphNormal, MorphProtect, MorphMove };
static void prepare_morph(DSP*d){
    memset(d->morphRole,MorphNormal,sizeof d->morphRole);
    if(d->v[11] || d->cookCount)return;
    int unit=d->sourceUnit?d->sourceUnit:(d->sourceBar%4?2:4);
    for(int first=0;first<d->count;first+=d->sourceBar){
        int end=first+d->sourceBar;
        if(end>d->count)end=d->count;
        int audible=0,quiet=0,inside=0;
        for(int j=first;j<end;j++)if(d->s[j].audible){
            audible++;
            quiet+=d->s[j].weight<.80f;
            inside+=(j-first)%unit!=0;
        }
        if(inside<2 || audible*2<end-first || quiet*4>=audible)continue;
        for(int j=first;j<end;j++){
            d->morphRole[j]=MorphProtect;
            if(!d->s[j].audible || (j-first)%unit==0)continue;
            int softer=0;
            for(int k=first;k<end;k++)
                if((k-first)%unit && d->s[k].audible && d->s[k].rms<d->s[j].rms)softer++;
            if(softer*3<inside*2)d->morphRole[j]=MorphMove;
        }
    }
}
// Prepare loudness rankings and fallback sample references on the loader thread.
void sprout_prepare(DSP*d){
    d->prepared=1;
    float top=0,maxpeak=0;
    for(int i=0;i<d->count;i++){
        top=fmaxf(top,d->s[i].rms);maxpeak=fmaxf(maxpeak,d->s[i].peak);
    }
    d->nactive=0;d->nlight=0;
    for(int i=0;i<d->count;i++){
        Clip*c=d->s+i;
        float rel=c->rms/fmaxf(1e-9f,top);
        c->weight=fminf(1,fmaxf(0,(rel-.22f)/.48f));
        if(d->v[11]){
            float low=0,all=0,hf=0;
            for(int j=0;j<c->len && j<4800;j++){
                float v=c->l[j];low+=.185f*(v-low);
                all+=v*v;hf+=(v-low)*(v-low);
            }
            c->color=fminf(1.f,2.8f*sqrtf(hf/fmaxf(.000001f,all)));
        }
        if(!d->v[11]){
            c->timbre=timbre_measure(c->l,c->r,c->len,c->rate);
            c->map=analyze_attacks(c->l,c->r,c->len,c->peak);
            // Estimate the leading edge in the original cell, once on load.
            // Diffuse sweeps and sustained tails are poor swing anchors.
            c->rise=-1;
            if(c->peak>.0001f && (c->map.n || c->timbre.focus>.065f)){
                for(int j=0;j<c->len && j<=c->len/2;j++){
                    if(fmaxf(fabsf(c->l[j]),fabsf(c->r[j]))>=.30f*c->peak){
                        c->rise=(float)j/c->len;break;
                    }
                }
            }
            // Stereo transient brightness. Do this once on the loader thread.
            double energy=1e-12,edge=0;
            for(int j=1;j<c->len && j<2400;j++){
                float l=c->l[j],r=c->r[j],dl=l-c->l[j-1],dr=r-c->r[j-1];
                energy+=l*l+r*r;edge+=dl*dl+dr*dr;
            }
            c->color=(float)sqrt(edge/(edge+.10*energy));
        }
        int neighbour=!d->v[11] && i+1<d->count;
        c->trail=neighbour?decay_prefix(c,c+1,0):0;
        c->decay=neighbour?decay_prefix(c,c+1,1):0;
        c->audible=(c->peak>.0001f && (c->peak>=maxpeak*.045f || rel>.085f));
        if(c->audible){
            d->active[d->nactive++]=i;
            if(c->weight<.80f)d->light[d->nlight++]=i;
        }
    }
    prepare_source_accent(d);
    fill_palette(d);
    d->sourceSteps=d->v[12];d->sourceBar=valid_bar(d->v[31]);
    if(d->sourceSteps<1)return;
    prepare_morph(d);
    install_plan(d,d->pendingPlan,0);
    // Allocate on the loader thread even for a later switch to a longer bar.
    int limit=FreeSteps*(SR*15/20)+16;d->capacity=limit;
    for(int i=0;i<3;i++)if(!d->take[i].samples)
        d->take[i].samples=calloc(2*limit,sizeof(float));
}
static void acquire_write(DSP*d){
    int read=d->ready;
    for(int i=0;i<3;i++){
        int empty=0;Take*t=&d->take[i];
        if(i!=read&&t->samples&&atomic_compare_exchange_strong(&t->busy,&empty,1)){
            d->writing=i;t->frames=0;return;
        }
    }
    d->writing=-1;
}
static void commit(DSP*d){
    if(d->writing>=0){
        int w=d->writing;d->take[w].busy=0;d->ready=w;d->writing=-1;
    }
    acquire_write(d);
}
int sprout_saved_frames(DSP*d){
    int i=d->ready;if(i<0)return 0;
    int empty=0;
    if(!atomic_compare_exchange_strong(&d->take[i].busy,&empty,1))return 0;
    int frames=d->take[i].frames;d->take[i].busy=0;return frames;
}
int sprout_copy(DSP*d,float*out,int size){
    for(int attempt=0;attempt<3;attempt++){
        int i=d->ready;if(i<0||!out)return 0;
        Take*t=d->take+i;int empty=0;
        if(!atomic_compare_exchange_strong(&t->busy,&empty,1))continue;
        int n=t->frames;
        if(n>0&&n<=size)memcpy(out,t->samples,2*n*sizeof(float));else n=0;
        t->busy=0;return n;
    }
    return 0;
}
void sprout_pair(DSP*a,DSP*b){
    if(!a || a==b || a->partner==b)return;
    a->trackMask=RouteA;
    if(b)b->trackMask=RouteB;
    a->heard=(DrumHistory){.prior=-1};
    if(b)b->heard=(DrumHistory){.prior=-1};
    a->lastFill=a->plainSteps=0;
    a->partner=b;
    a->ready=-1;
}
static int valid_period(int ticks){
    return ticks==60 || ticks==40 || ticks==DeckNormalTicks || ticks==24 || ticks==20 || ticks==15;
}
void sprout_deck_ticks(DSP*d,int ticks){
    if(d && valid_period(ticks))d->requestedTicks=ticks;
}
void sprout_deck_hold(DSP*d,int ticks){
    if(d)d->holdTicks=valid_period(ticks)?ticks:0;
}
void sprout_pitch_link(DSP*leader,int linked){
    if(leader)leader->pitchLinked=linked!=0;
}
void sprout_meter_link(DSP*leader,int linked){
    if(leader)leader->meterLinked=linked!=0;
}
void sprout_glue(DSP*d,float amount){
    if(!d)return;
    d->glueTarget=isfinite(amount)?fminf(1.f,fmaxf(0.f,amount)):0.f;
}
void sprout_eq_set(DSP*d,int i,int hz,int db,int q){
    if(d && (unsigned)i<3)atomic_store_explicit(&d->eq.band[i].control,eq_pack(hz,db,q),memory_order_relaxed);
}
int sprout_eq_read(const DSP*d,int i,int parameter){
    if(!d || (unsigned)i>=3)return 0;
    uint64_t c=d->eq.band[i].control;
    return parameter==0 ? eq_hz(c) : parameter==1 ? eq_db(c) : eq_q(c);
}
void sprout_boom_set(DSP*d,int amount){if(d)d->eq.amount=dj_clamp(amount,0,100);}
int sprout_boom_get(const DSP*d){return d ? d->eq.amount : 0;}
void sprout_dj_dual(DSP*d,int lowCut,int highCut,int q){
    if(d)atomic_store_explicit(&d->djControl,dj_pack(lowCut,highCut,q),memory_order_relaxed);
}
int sprout_dj_low(const DSP*d){return d?dj_low(d->djControl):0;}
int sprout_dj_high(const DSP*d){return d?dj_high(d->djControl):0;}
void sprout_dj_set(DSP*d,int sweep,int q){
    int x=dj_clamp(sweep,-DJRange,DJRange);
    sprout_dj_dual(d,x,-x,q);
}
int sprout_dj_sweep(const DSP*d){
    unsigned v=d?d->djControl:0;
    int low=dj_low(v),high=dj_high(v);
    return low && high ? 0:low-high;
}
int sprout_dj_resonance(const DSP*d){return d?dj_q(d->djControl):DJNeutralQ;}
void sprout_track_gain(DSP*d,int percent){
    if(d)d->trackPercent=percent<0?0:percent>100?100:percent;
}
// Only performance controls follow A. Seeds, evolution locks, source
// properties, macro values and accent profiles belong to each track.
static void follow_transport(DSP*b,const DSP*a){
    // A concurrent unlink followed by a B edit must win over an in-flight
    // copy of A's previous pitch.
    int previous=b->v[39];
    if(a->pitchLinked){
        int pitch=a->v[39];
        if(previous!=pitch)atomic_compare_exchange_strong(&b->v[39],&previous,pitch);
    }
    static const int key[]={0,7,13,26,40,42,43,RouteThin,RouteMorph,FXThinDepth,FXThinRise,FXReplyLevel,FXReplyDensity,FXReplyShift,FXMorphAmount};
    for(unsigned i=0;i<sizeof key/sizeof *key;i++){
        int v=a->v[key[i]];
        if(b->v[key[i]]!=v)b->v[key[i]]=v;
    }
}
static void reset_track(DSP*d,int mainTrack){
    d->trackLevel=d->trackTarget=.01f*d->trackPercent;
    eq_target(&d->eq,d->v[13] && !d->v[11],1);
    dj_target(&d->dj,d->djControl,d->v[13] && !d->v[11],1);
    d->trackRamp=0;d->firstRoute=1;d->routeFade=0;d->awaitOnwardInput=0;
    fx_controls(&d->fx,d->v,1);
    duo_reset(&d->duo);loop_reset(d->loop);
    d->loopFade=0;d->loopLast=(Pair){0};
    d->scratch.motion=(ScratchMotion){0};
    d->scratch.pulse=(ScratchPulse){0};
    audition_reset(&d->audition);
    live_reset(&d->live);
    d->gridTick=0;d->ticks=d->requestedTicks;d->holdTicks=0;d->home=(DeckReturn){0};
    d->rendered=0;d->cursorSerial=0;d->activeOrigin=d->requestedOrigin;
    d->form=(LoopForm){0};
    d->heard=(DrumHistory){.prior=-1};
    d->localBars=0;d->idx=0;d->frames=0;d->head=0;d->v[9]=d->v[10]=-1;
    memset(d->voices,0,sizeof(d->voices));
    memset(&d->phrase,0,sizeof d->phrase);
    install_plan(d,d->pendingPlan,0);
    d->groupGain=d->groupTarget=1;d->accent.slot=0;
    d->accentBar=0;d->accentPrior=-1;d->styleMeasure=0;
    d->cookHits=0;d->v[CookHits]=0;
    d->fillPreview=0;d->lastFill=d->plainSteps=0;
    d->v[27]=d->v[28]=d->v[29]=d->v[30]=d->v[32]=d->v[33]=0;
    d->current=(Reader){.clip=-1};d->previous=d->current;d->joining=0;d->repeatWait=0;d->settle=0;d->rollLeft=0;
    stereo_clear(&d->master);glue_reset(d->glue);
    d->focus.midState=d->focus.sideState=0;
    d->focus.mix=d->focusEnabled && !d->v[13] ? 1:0;
    d->written=0;d->spliceLeft=0;d->priorSource=-1;
    memset(&d->resonance,0,sizeof d->resonance);
    atomic_fetch_and(&d->v[ResonateGate],Down);
    memset(&d->echo,0,sizeof d->echo);
    memset(&d->capturedEcho,0,sizeof d->capturedEcho);
    space_reset(&d->space);space_reset(&d->capturedSpace);
    freeze_reset(d->hold);d->appliedPanel=1;d->waitingEcho=0;d->waitingRoom=0;
    atomic_fetch_and(&d->v[24],Down);atomic_fetch_and(&d->v[25],Down);
    d->v[21]=(d->v[21]&Down) ? Down|Edge:0;
    d->v[22]=cuts_stage(d->hold);d->v[23]=d->v[41]=0;
    d->v[34]=(d->v[34]&Down) ? Down|Edge:0;
    d->v[35]=freeze_stage(d->hold);d->v[36]=0;
    atomic_fetch_and(&d->v[14],Down);atomic_fetch_and(&d->v[19],Down);
    d->v[16]=0;d->v[17]=0;d->v[18]=0;d->v[20]=0;
    d->level=d->v[5]*.01f;
    d->barPos=0;
    if(d->writing>=0)d->take[d->writing].busy=0;
    d->writing=-1;
    if(mainTrack)acquire_write(d);
}
void sprout_reset(DSP*d){
    d->trackMask=RouteA;
    reset_track(d,1);
    if(d->partner){
        follow_transport(d->partner,d);
        reset_track(d->partner,0);
    }
}
// A saved seed reproduces the same edits, even with a different I/O buffer.
static uint32_t mix(uint32_t a){
    a ^= a >> 16;a*=0x7feb352d;a ^= a >> 15;a*=0x846ca68b;a ^= a >> 16;return a;
}
static double rnd(uint32_t s,int lane){return mix(s+lane*0x9e3779b9u)*(1./4294967296.);}
// Scale the chance of applying the chosen C edit, never layer a delayed
// copy of the drum. A held seed yields the same edits after recall.
static int morph_step(DSP*d,unsigned seed,int morph){
    if(morph<0)return -1;
    int amount=d->v[FXMorphAmount];
    return amount==100 || rnd(seed,79)<.01*amount ? morph:-1;
}
static int alternate(DSP*d,int old,double chaos,unsigned seed){
    int light=d->nlight>1 && !d->v[11] && chaos<.52+.48*rnd(seed,50);
    int *list=light?d->light:d->active,n=light?d->nlight:d->nactive;
    if(!n)return old;
    int j=(int)(rnd(seed,3)*n);
    if(n>1&&list[j]==old)j=(j+1)%n;
    return list[j];
}
#include "Variation.h"
// A muted lane still plays the rhythm of the shared Quick Cook bank.
// Only the audio thread consults this flag. With no material sounding,
// the original muted-lane rules for A/B improvisation still apply.
static inline int plays_rhythm(const DSP*d){
    return d->drivesMaterial || d->trackPercent>0;
}
#include "Form.h"
#include "Inflection.h"
#include "Jazz.h"
// The old reader must never leak the following drum when jumping. Prefer
// an analyzed, attack-free continuation. If it is unavailable, bridge a
// few milliseconds from the outgoing waveform in reverse with a smooth
// amplitude taper. Extend to a delayed entrance without moving the beat.
static void prepare_splice(DSP*d,int play,int offset,int compare,int bend){
    Reader*prior=&d->previous;
    Reader*incoming=&d->current;
    if(!d->joining || incoming->copies || prior->copies || prior->tail ||
       prior->clip<0 || !d->written || prior->release || prior->reverse || prior->twice)return;
    Clip*before=d->s+prior->clip;
    Clip*after=play?d->s+incoming->clip:NULL;
    int fade=play?192:432;
    if(after){
        float a=0;
        for(int j=0;j<96 && j<after->len;j+=3)a=fmaxf(a,fmaxf(fabsf(after->l[j]),fabsf(after->r[j])));
        if(a>.4f*after->peak)fade=84;
    }
    if(compare)fade=JOIN;
    int length=(play?offset:0)+fade;
    if(length>1872)length=1872;
    d->spliceLeft=d->splice=length;
    d->spliceIn=fade;
    d->spliceDuck=0;
    d->joining=0;
    // An offset leaves unread samples inside the outgoing fragment.
    double rate=prior->warp.active?prior->warp.rate:prior->speed;
    int budget=prior->delay+(int)(before->trail/rate);
    d->continuation=budget>=length+2;
    // On a jump the new attack keeps its original timing. Only the
    // outgoing reader may run longer, through the measured decay of its
    // recorded neighbour. Never layer the same recording over itself on
    // adjacent slices. Two bass-heavy hits get less overlap and more duck.
    if(after && !compare && !bend && !prior->thin && !incoming->thin &&
       prior->clip+1!=incoming->clip && before->decay>12){
        float bass=fminf(before->timbre.low,after->timbre.low);
        int safe=prior->delay+(int)floor((before->decay-12)/rate);
        int cap=(int)fmin(incoming->span*.50,3024-1440*bass);
        int tail=safe<cap?safe:cap;
        if(tail>=length+144){
            d->spliceLeft=d->splice=length=tail;
            d->continuation=1;
            d->spliceDuck=after->audible?.30f+.42f*bass:.08f;
        }
    }
    if(d->continuation && prior->warp.active)prior->tail=length;
}
#include "MorphPerformance.h"
// Meter positions refer to the audible transport, never the instant a
// key arrived. A new meter takes effect on the same sample as its cursor.
static void scratch_clock(Scratch*s,const DSP*clock){
    BarGrid grid=playing_grid(clock);
    int unit=grid.unit,beats=grid.beats;
    if(unit<1 || beats<1)return;
    int bar=beats*unit,index=clock->v[9],at=index%bar;
    int start=0,end=bar;
    if(grid.mask>1){
        for(int j=1;j<beats;j++)if(grid.mask&(1u<<j)){
            if(j*unit>at){end=j*unit;break;}
            start=j*unit;
        }
    }else if(clock->freeFrames && !clock->v[MeterActive]){
        // The 64 cells of a free take are display positions. Pick one,
        // two, four or eight responses according to the actual lap time.
        int width=FreeSteps;
        double pair=8.*SR*150./fmax(400,clock->v[0]);
        while(width>8 && width*clock->stepFrames>1.5*pair)width/=2;
        start=at/width*width;end=start+width;
    }else{
        // 4/4 and cut time: two pairs. With no written grouping keep a
        // final triple together, and honor the common compound eighths.
        int pair=unit==2 && beats%3==0?6:unit==2?4:8;
        while(end-start>pair+(pair==6?0:pair/2)){
            if(at<start+pair){end=start+pair;break;}
            start+=pair;
        }
    }
    if(grid.cycle>index && grid.cycle-index<end-at)end=at+grid.cycle-index;
    int span=end-start,offset=at-start;
    // A history window is at most two quarters at the slowest supported
    // speed. Use smaller half-speed spans for a longer compound group.
    int width=8;
    if(clock->freeFrames && !clock->v[MeterActive]){
        width=span;
        while(width>1 && width*clock->stepFrames>144000)width/=2;
    }
    int half=offset%width,remain=width-half;
    if(remain>span-offset)remain=span-offset;
    // Preserve C9's original half-speed boundaries. Only C10 needs to
    // resolve recorded meters to the groups shown by the beat lights.
    unsigned groups=scratch_groups(beats,grid.mask);
    unsigned split=beats==6 && grid.mask<=1?9u:groups;
    if(split && grid.mask<=1){
        start=0;end=bar;
        for(int j=1;j<beats;j++)if(split&(1u<<j)){
            if(j*unit>at){end=j*unit;break;}
            start=j*unit;
        }
        if(grid.cycle>index && grid.cycle-index<end-at)end=at+grid.cycle-index;
        span=end-start;offset=at-start;
    }
    int stroke=span<4?0:4;
    if(clock->freeFrames && !clock->v[MeterActive] && span>8)stroke=span/2;
    ScratchPulse*p=&s->pulse;
    // Re-evaluate at the bar line, not in the middle of a hand movement.
    // Free recordings have display cells rather than measured beats.
    if(!at){
        p->pace=clock->freeFrames && !clock->v[MeterActive]?(ScratchPace){0}:
                scratch_pace(beats,unit,span,clock->stepFrames);
        p->pace.total=bar;
    }
    p->pace.index=at;
    if(at && !offset)scratch_listen(p);
    if(!offset){
        // Count real measures, including odd and alternating meters.
        // Holding Q repeats the current articulation. No per-hit draws.
        if(!at && clock->idx>1 && s->motion.held && !clock->v[6])p->lap++;
        if(!s->motion.held || (!at && !(p->lap&3u) && !clock->v[6]))
            p->seed=mix((unsigned)clock->performance+(p->lap>>2)*0x9e3779b9u);
    }
    int role=offset?p->role:groups?scratch_group_role(groups,beats,start/unit,p->lap):ScratchRegular;
    scratch_tick(p,offset,span,half,remain,stroke,clock->frames,clock->stepFrames,role);
    if(!offset){p->closing=end==bar;p->opening=!start;}
}

#include "Cook.h"
// Project the same choices for the renderer and the accent preview. The
// audio thread owns its history. A preview advances only local copies.
typedef struct {
    int play,shuffle,which,style,rev,twice,shortCut,copies;
    double protect,chaos;
    float shape,damp;
} SlicePlan;
static SlicePlan plan_slice(DSP*d,BarGrid grid,int index,unsigned seed,int compare,
                            int tails,int morph,unsigned stamp,int*prior,int*wait,FormSpan form,unsigned roles){
    morph=morph_protect(grid,index,morph);
    int bend=morph>=0;
    int original=compare?(grid.offset+index)%d->count:grid_index(d,grid,index);
    double chaos=compare?0:d->v[2]*.01;
    double fill=compare?1:d->v[1]*.01;
    // A bar can start with a pickup or a rest. Keep the recorded slice
    // itself, even in 4/4 where there is no group accent mask.
    int bar=grid.beats*grid.unit;
    int downbeat=!tails && !compare && morph<5 && bar>0 && bar!=FreeSteps && index%bar==0;
    // Keep high-energy attacks in place until the top third of the dial.
    // At 0, density always mutes playback, including tails on subsequent steps.
    double anchor=tails?0:d->s[original].weight;
    if(!compare && grid_start(grid,index) && d->s[original].audible)anchor=fmax(anchor,.94);
    // Density and feel follow the source, not the shuffle dial.
    double protect=anchor;
    double keep=fill+protect*(fmin(1,fill*3.5)-fill);
    int play=fill>0 && (downbeat || rnd(seed,1)<keep);
    double shield=anchor;
    if(!tails && d->morphRole[original]==MorphMove && index%grid.unit)shield=fmin(shield,.24);
    if(!tails && !d->s[original].audible)shield=1;
    double open=fmax(0.,(chaos-.56)/.44);
    open=open*open*(3.-2.*open);
    int shuffle=!downbeat && rnd(seed,2)<chaos*(1-shield*(1-open));
    // Keep the locked base plan stable across loop wraps and C/S gestures.
    if(!index)*prior=-1;
    if(spiritual_style(d->v[15]) && !tails && !d->s[original].audible)shuffle=0;
    int base=shuffle?reorder(d,grid,index,original,chaos,seed,*prior,tails):original;
    Inflection voice={.gain=1.f,.donor=base};
    int jazz=d->v[15];
    if((roles || jazz_style(jazz)) && play && !compare && !tails && !downbeat && morph<5){
        if(jazz_style(jazz)){
            if(!bend)voice=jazz_line(d,grid,form,index,stamp,roles,base,(float)fill,jazz);
        }else voice=inflect(d,grid,form,index,stamp,roles,base,fill);
        if(base!=voice.donor){base=voice.donor;shuffle=1;}
    }
    if(play && !compare && !tails && !bend && !jazz_style(jazz) && (roles>>12))
        voice.gain*=duet_touch(d,grid,form,index,roles,d->s+base);
    *prior=play?base:-1;
    int style=bend?morph:0;
    int relative=bend && style<5 && d->morphRole[original]!=MorphNormal;
    int which=bend&&!morph_gesture(style)&&shuffle&&!tails&&!relative?alternate(d,original,chaos,seed):base;
    int rev=0,twice=0,shortCut=0;
    if(*wait>0)(*wait)--;
    // The two historical E gestures predate protected rests and accents.
    // 0.1 repeated the head at source rate; 0.2/0.3 sped up the entire
    // loop slice. Preserve both seed maps, including their reverse odds.
    int classic=style==5,spin=style==6,copies=1;
    if(classic || spin){
        play=fill>0;shuffle=1;
        seed=mix(stamp+index*97871u);
        which=classic?(int)(rnd(seed,3)*d->count):alternate(d,original,1.,seed);
        copies=2+(int)(rnd(seed,5)*3);
        rev=rnd(seed,6)<(classic?.45:.40);
    }else if(bend&&play&&!downbeat&&!morph_gesture(style)){
        int editable=relative ? d->morphRole[original]==MorphMove && index%grid.unit!=0
                              : tails || (anchor<.90 && d->s[which].weight<.90f);
        if(!d->s[which].audible || (!tails&&!d->s[original].audible))play=0;
        else if(editable){
            if(style==1){
                // Dub: remove consecutive weak fragments together. No repeats or FX sends.
                unsigned beat=mix(stamp+(index/4)*97871u);
                int half=rnd(beat,32)<.5?0:1;
                if(((index/2)&1)==half)play=0;
            }else if(style==2){
                // Displace the source by multiples of three within this bar.
                // Search in both directions, skipping loud notes, never filling rests.
                int bar=d->sourceBar,first=original-original%bar;
                int size=d->count-first<bar?d->count-first:bar;
                int dir=rnd(stamp,first+40)<.5?1:-1;
                // Try the characteristic three- and six-step offsets first.
                // In rolls the available subdivisions can be between them.
                static const int offsets[]={3,6,9,2,1,4,5};
                int found=0;
                for(int k=0;k<(relative?7:2) && !found;k++)for(int sign=1;sign>=-1;sign-=2){
                    int n=offsets[k]*dir*sign;
                    int pick=first+(original-first+n+size*12)%size;
                    const Clip*other=d->s+pick;
                    int donor=relative ? d->morphRole[pick]==MorphMove : tails || other->weight<.8f;
                    if(pick!=which && other->audible && donor){
                        which=pick;shuffle=1;found=1;break;
                    }
                }
            }else if(style==3){
                // Truncate the source at one or two thirds. A single quiet
                // rearticulation can occur at most once per beat.
                if(!*wait && rnd(seed,34)<.53){
                    twice=1;*wait=4;
                }
                shortCut=twice || rnd(seed,35)<.48 ? 3:2;
            }else if(style==4){
                rev=1;
                if(rnd(seed,36)<.28){
                    shuffle=1;which=alternate(d,which,.4,seed);
                }
            }else{
                double edit=rnd(seed,29);
                if(edit<.22)play=0;
                else if(edit<.42 && *wait==0){
                    twice=1;*wait=7;
                }
                else if(edit<.70)rev=1;
                else if(edit<.90){
                    shuffle=1;
                    which=alternate(d,which,.4,seed);
                }
            }
        }
    }
    if(!bend)twice=voice.roll;
    return (SlicePlan){play,shuffle,which,style,rev,twice,shortCut,copies,protect,chaos,voice.gain,bend?0:voice.damp};
}
#include "Material.h"
// Attenuate only the excess attack of an unusually loud donor.
static float borrow_trim(const DSP*d,BarGrid grid,int index,int which){
    const Clip*c=d->s+which,*original=d->s+grid_index(d,grid,index);
    float excess=(c->rms-original->rms)/(.008f+c->rms+original->rms);
    return .34f*fmaxf(0,excess);
}
#include "Dialogue.h"

// For longer takes and alternating plans a single stored shape cannot
// describe every bar. Decide only after both readers have chosen their
// actual strokes. The result depends on those strokes, not a live follower.
static void balance_pair(DSP*a,DSP*b){
    Reader*l=&a->current,*r=&b->current;
    if(a->v[11] || b->v[11] || a->cookCount || b->cookCount ||
       !a->trackPercent || !b->trackPercent || l->clip<0 || r->clip<0 ||
       (!a->v[3] && !b->v[3]) || abs(l->delay-r->delay)>720)return;
    const PlayedStep x=a->heard.pending,y=b->heard.pending;
    if(x.low<.45f || y.low<.45f || x.power<.23f || y.power<.23f)return;
    int headA=a->v[31]>0 && a->v[9]%a->v[31]==0;
    int headB=b->v[31]>0 && b->v[9]%b->v[31]==0;
    if(!headA && !headB)return;
    int shortA=a->v[12]==a->v[31] && !is_pattern(a->activePlan) && !jazz_style(a->v[15]);
    int shortB=b->v[12]==b->v[31] && !is_pattern(b->activePlan) && !jazz_style(b->v[15]);
    if(shortA && shortB)return;
    // Never attenuate a stroke already handed off by the one-bar planner.
    if((headA && shortA && ((a->performance>>44)&DuetBass)) ||
       (headB && shortB && ((b->performance>>44)&DuetBass)))return;
    float lowA=x.low*x.power*a->trackPercent,lowB=y.low*y.power*b->trackPercent;
    float ratio=fminf(lowA,lowB)/fmaxf(.001f,fmaxf(lowA,lowB));
    if(ratio<.22f)return;
    // A fixed part stays intact. Otherwise favour the downbeat, then
    // the stronger bass stroke. A keeps an exact tie.
    DSP*support=!a->v[3]?b:!b->v[3]?a:headA!=headB?(headA?b:a):lowB>1.08f*lowA?a:b;
    float weight=depth_between(.01f*support->v[3],.19f,.93f);
    float trim=1.f-.36f*weight*depth_between(ratio,.22f,.80f);
    support->current.gain*=trim;
    support->heard.pending.power*=trim;
}

// A cue is an extra lift over the metrical pattern. Round-off around
// unity, time offsets by themselves and missing template points do not count.
static inline int lifted(float gain){return gain>1.0001f;}
static uint64_t projected_accents(DSP*d,int preview,const SproutCursor*cursor){
    if(!d || !d->count || !d->sourceSteps || !d->v[1] || d->v[13] || !d->trackPercent)return 0;
    int slot=d->v[15];
    int jazz=jazz_style(slot);
    if(slot!=SourceAccent && !jazz && !profile_slot(slot))return 0;
    if(jazz && (d->v[11] || d->cookCount))return 0;
    const Profile*feel=profile_slot(slot)?d->groove+slot:NULL;
    if(feel && !feel->n)return 0;

    uint64_t phase=preview?0:cursor?cursor->accentPhase:d->accentBar;
    unsigned origin=(unsigned)(phase>>32);
    unsigned measure=preview?0:cursor?cursor->styleMeasure:d->styleMeasure;
    BarGrid grid=meter_grid(d,cursor?cursor->signature:d->v[MeterActive]);
    if(is_pattern(cursor?cursor->plan:d->activePlan)){
        grid.offset=preview?0:cursor?cursor->barOffset:d->sourceOffset;
        grid.cycle=grid.beats*grid.unit;
    }
    grid.offset+=cursor?cursor->origin:d->activeOrigin;
    int start=(int)(unsigned)phase,bar=grid.beats*grid.unit;
    if(start<0 || start>=grid.cycle || bar<1 || bar>BarSteps)return 0;
    int count=grid.cycle-start;
    if(count>bar)count=bar;
    int tails=d->v[11],morph=(d->trackMask&d->v[RouteMorph])&&d->v[7]==2&&d->v[FXMorphAmount]?d->v[42]:-1;
    if(morph==MorphHalf || morph==MorphScratch)morph=-1;
    int prior=preview?-1:cursor?cursor->prior:d->accentPrior,wait=0;
    uint64_t performance=cursor?cursor->seed:d->performance;
    unsigned stamp=(unsigned)performance,roles=(unsigned)(performance>>32);
    uint64_t marks=0;
    int thin=preview?0:cursor?cursor->thin:d->v[27];
    if(d->cookCount){
        // Quick Cook can have several syllables, or none, in a grid cell.
        float density=d->v[1]*.01f,chaos=d->v[2]*.01f;
        for(int j=0;j<d->cookCount;j++){
            int index=(int)cook_time(d,j,grid.cycle);
            if(index<start || index>=start+count)continue;
            unsigned base=step_seed(stamp,index,grid.cycle);
            int style=morph_protect(grid,index,morph_step(d,base,morph)),bend=style>=0;
            unsigned h=mix(base+4909u*j);
            float strength=d->velocity[j];
            if(rnd(h,27)>density+(1-density)*strength*strength*density)continue;
            int head=grid_start(grid,index);
            if(!head && ((thin && strength<.74f*thin/8.f) || (bend && style==1 && strength<.74f)))continue;
            int which=rnd(h,1)<chaos*(1-.78f*strength)?alternate(d,j,chaos,h):j;
            if(bend && !head && !morph_gesture(style) && style!=1 && style!=3 && style!=4)which=alternate(d,which,1,h);
            if(!d->s[which].audible && !(d->speech && d->v[CookSource]))continue;
            float gain=feel?feel->gain[profile_index(feel,grid,index,origin,measure)]:d->accent.natural[which];
            if(lifted(gain))marks|=UINT64_C(1)<<(index-start);
        }
        return marks;
    }
    FormSpan span=form_span(d,grid,cursor?cursor->plan:d->activePlan,preview?0:cursor?cursor->position:d->patternIndex);
    float level[BarSteps];
    if(feel && !tails)bar_accents(d,grid,start,count,origin,measure,feel,level);
    for(int i=0;i<count;i++){
        int index=start+i;
        unsigned seed=stroke_seed(stamp,index,grid.cycle,tails,span);
        SlicePlan plan=plan_slice(d,grid,index,seed,0,tails,morph_step(d,seed,morph),stamp,&prior,&wait,span,roles);
        if(!plan.play || !d->s[plan.which].audible)continue;
        float gain=jazz?1.f:!feel?d->accent.natural[plan.which]:
                   tails?feel->gain[profile_index(feel,grid,index,origin,measure)]:level[i];
        if(lifted(gain*plan.shape) && (!thin || grid_spare(d,grid,index,slot,thin,origin,measure)))
            marks|=UINT64_C(1)<<i;
    }
    return marks;
}
uint64_t sprout_accent_marks(DSP*d,int preview){return projected_accents(d,preview,NULL);}
uint64_t sprout_cursor_accents(DSP*d,const SproutCursor*cursor){return projected_accents(d,0,cursor);}
// Density suppresses new attacks. A retained stroke can finish using
// its own delayed frames and the attack-free prefix of its source neighbour.
// Budgets are in output frames. Leave room for the interpolation filter.
static int density_tail(const DSP*d,const Reader*q,int span){
    if(q->clip<0 || q->release || q->reverse || q->twice || q->copies || q->thin)return 0;
    const Clip*c=&d->s[q->clip];
    double rate=q->warp.active?q->warp.rate:q->speed;
    if(rate<=0)return 0;
    int safe=q->delay+(int)floor((c->decay-12)/rate);
    int cap=(int)fmin(5184,span*.72); // at least 28% of the rest stays empty
    return safe<1?0:safe<cap?safe:cap;
}
// A look ahead is needed only if a new attack leaves too little room
// AFTER the grid line. Preview on local history, never alter the seed,
// accent display or clock. At a new bar the downbeat is protected.
static int density_rest_next(DSP*d,int index,int steps,int bar,FormSpan form){
    int next=index+1;
    if(next>=steps || bar<=0 || next%bar==0)return 0;
    int prior=d->priorSource,wait=d->repeatWait;
    uint64_t performance=d->performance;
    unsigned stamp=(unsigned)performance,seed=form_seed(stamp,next,form);
    return !plan_slice(d,playing_grid(d),next,seed,0,0,-1,stamp,&prior,&wait,form,(unsigned)(performance>>32)).play;
}
// Commit both transport positions before scheduling either voice. This
// lets either lane start and stop supporting on the lead’s exact boundaries.
typedef struct {
    BarGrid grid;
    FormSpan form;
    int index,compare,morph,shift,tails,steps,currentBar;
} TrackTick;
static TrackTick begin_tick(DSP*d,double host,const DSP*leader,int leaderTick,int bypass,int morph){
    int changed=0;
    uint64_t requested=d->pendingPlan,active=d->activePlan;
    if(d->cursorSerial)d->gridTick+=d->ticks;
    int hold=(requested==active && !(d->freeFrames && !d->v[MeterActive]))?d->holdTicks:0;
    if(d->home.period && d->requestedTicks!=d->home.period)hold=0;
    int returned=return_deck_clock(d,active,hold);
    borrow_deck_clock(d,hold);
    int currentBar=d->v[31],mixed=is_pattern(active);
    int due=mixed?(!d->idx || d->v[9]+1>=currentBar)
                 :d->idx%(unsigned)(currentBar==FreeSteps?FreeSteps:valid_bar(currentBar))==0;
    int downbeat=due,apply=requested!=active && !d->home.period,pos=0;
    if(leader && leaderTick && leader->meterLinked && !leader->home.period && !d->home.period && leader->ticks==d->ticks && d->requestedTicks==d->ticks){
        // A ran first at this exact sample. Re-link on its next downbeat,
        // including two sequences whose signatures match but phases don't.
        int primaryBar=leader->v[31];
        uint64_t first=leader->activePlan;
        downbeat=is_pattern(first)?leader->v[9]==0:
            (leader->idx-1u)%(unsigned)(primaryBar==FreeSteps?FreeSteps:valid_bar(primaryBar))==0;
        if(first==requested && is_pattern(first)){
            pos=leader->patternIndex;
            if(!due || !mixed || (d->idx?(d->patternIndex+1)%pattern_count(active):0)!=pos)apply=1;
        }else if(primaryBar==currentBar && !due)apply=1;
    }
    int advanced=0;
    if(apply && downbeat){
        // Only an explicit edit invalidates the previous take. An ordinary
        // bar transition keeps the fractional clock, FX and capture intact.
        int wasRunning=d->idx!=0;
        float lastL=d->phrase.prevL,lastR=d->phrase.prevR;
        memset(&d->phrase,0,sizeof d->phrase);
        d->phrase.prevL=lastL;d->phrase.prevR=lastR;
        install_plan(d,requested,pos);changed=1;
        mixed=is_pattern(requested);
        d->idx=wasRunning?(unsigned)d->v[12]:0;
        d->barPos=0;d->ready=-1;
        if(d->writing>=0)d->take[d->writing].frames=0;
    }else if(mixed && due && d->idx){
        pattern_bar(d,active,(d->patternIndex+1)%pattern_count(active),1);
        advanced=1;
    }
    currentBar=d->v[31];
    d->spliceLeft=0;
    int steps=d->v[12];if(steps<1)steps=16;
    // Persistent speed edits commit only on a local downbeat.
    if(!d->home.period && (downbeat || !d->cursorSerial)){
        int next=d->freeFrames && !d->v[MeterActive]?DeckNormalTicks:d->requestedTicks;
        if(d->ticks!=next){
            d->ticks=next;
            d->barPos=0;
            if(d->writing>=0)d->take[d->writing].frames=0;
        }
    }
    int tempo10=d->v[0];
    double base=SR*150./fmax(400,tempo10);
    if(d->freeFrames && !d->v[MeterActive]){
        double frames=round((double)d->freeFrames*d->reference10/fmax(400,tempo10));
        base=fmin(24.*SR,frames)/FreeSteps;
    }
    // A free loop sets the duration of the shared grid from its audio.
    // Derive B's subdivisions from that same grid even between A ticks.
    if(leader && leader->freeFrames && !leader->v[MeterActive])
        base=leader->stepFrames;
    if(leader && leaderTick && leader->ticks==d->ticks && d->gridTick==leader->gridTick){
        d->stepFrames=leader->stepFrames;
        d->frames=leader->frames;
    }else{
        d->stepFrames=d->ticks==DeckNormalTicks ? base:base*((double)d->ticks/DeckNormalTicks);
        d->frames+=d->stepFrames;
        double boundary=round(d->frames);
        if((d->printTempo || d->ticks!=DeckNormalTicks) && fabs(d->frames-boundary)<1e-8)d->frames=boundary;
    }
    double step=d->stepFrames;
    int index=mixed?(changed || advanced || !d->idx?0:d->v[9]+1):(int)(d->idx%(unsigned)steps);
    d->idx++;
    int tails=d->v[11],compare=d->v[13]&&!tails;
    int bend=morph>=0;
    int boundary=!index && (!mixed || d->patternIndex==0) && d->v[9]>=0;
    d->v[9]=index;d->v[10]=-1;
    int realigned=changed || returned;
    if(changed || !index || (currentBar>0 && !(index%currentBar))){
        if(d->activeOrigin!=d->requestedOrigin){
            d->activeOrigin=d->requestedOrigin;realigned=1;
            d->priorSource=-1;d->accent.slot=0;
        }
        // One small snapshot per bar, including the absolute template phase
        // for short sources that wrap halfway through a longer groove.
        // Local bar count, independent of the number of sixteenths in
        // the previous measure, the other deck and the source length.
        if(d->idx==1u)d->styleMeasure=0;
        else d->styleMeasure++;
        d->accentPrior=d->priorSource;
        d->accentBar=((uint64_t)(d->idx-1u-(unsigned)index)<<32)|(unsigned)index;
    }
    // The grid includes the file origin. Read it after the bar-line
    // commit so the first sound, its marker and the preview always agree.
    BarGrid grid=playing_grid(d);
    FormSpan form=form_span(d,grid,d->activePlan,d->patternIndex);
    if(leader || d->partner){
        DrumHistory*h=&d->heard;
        h->pending=(PlayedStep){0};
        h->nextReset=realigned;
        h->nextPeriod=plays_rhythm(d) && d->v[1]?form.length:0;
        h->nextBar=currentBar;
        h->nextStart=currentBar>0 && !(index%currentBar);
        h->nextGroup=grid.unit*2;
        if(grid.mask>1)for(int j=grid.beats-1;j>0;j--){
            if(grid.mask&(1<<j)){h->nextGroup=(grid.beats-j)*grid.unit;break;}
        }
        if(realigned || !index)h->prior=-1;
    }
    if(!tails){
        // Advance only after a full source loop or alternating-meter plan.
        // C and original comparison are temporary performance overlays.
        // Keep the same underlying phrase clock, even across a wrap.
        if(currentBar>0 && !(index%currentBar))d->localBars++;
        advance_form(d,leader,form,index,boundary,changed);
    }else if(boundary && !d->v[6] && !bend && !compare){
        uint64_t old=d->performance,next=(unsigned)next_variation((unsigned)old,d->idx,d->v[3]);
        if(next!=old)atomic_compare_exchange_strong(&d->performance,&old,next);
    }
    live_tick(&d->live,host,step/SR,d->v[31],changed,advanced,bypass || leader!=NULL);
    if(!leader){
        DubState*bank=&d->live.dub;
        Material*m=&bank->material;
        if(realigned || !m->variation || !dub_materials(bank->stack))m->form.started=0;
        if(m->variation && currentBar>0 && index%currentBar==0)
            material_bar(&m->form,d->v[6],(unsigned)d->performance);
        dub_tick(&d->live,d->v[31],bypass);
        if(currentBar>0)loop_tick(d,index%currentBar,currentBar);
    }
    int shift=compare?0:d->v[39];
    d->pitchRatio=shift?exp2f(fminf(120.f,fmaxf(-120.f,shift))/120.f):1.f;
    if(leader)d->duo.scoreStep=-1;
    phrase_step(d,index,compare);
    return (TrackTick){grid,form,index,compare,morph,shift,tails,steps,currentBar};
}
static void play_tick(DSP*d,TrackTick t,int paired,int support){
    BarGrid grid=t.grid;
    FormSpan form=t.form;
    int index=t.index,compare=t.compare,morph=t.morph,shift=t.shift;
    int tails=t.tails,steps=t.steps,currentBar=t.currentBar;
    double step=d->stepFrames;
    d->groupTarget=compare || support?1.f:group_gain(d,index);
    int slot=compare || support?0:d->v[15],late=0;
    const Profile*feel=(profile_slot(slot) && d->groove[slot].n)?d->groove+slot:NULL;
    if(!feel)d->accent.slot=0;
    else{
        int cell=groove_index(d,index,feel);
        if(!feel->period || tails || d->cookCount)
            late=(int)fmin(384.,feel->late[cell]*step);
        else if(currentBar>0 && !grid_start(grid,index) && index%currentBar){
            // Preserve the large beat. Tighten the moving subdivisions
            // progressively above 130 BPM and bound the splice at 30 ms.
            double fast=fmin(1.,fmax(0.,(720000./step-130.)/110.));
            double factor=(1.-.48*fast)*(grid.unit==2?.76:1.);
            late=(int)fmin(1440.,feel->late[cell]*step*factor);
        }
        if(late<48)late=0;
    }
    if(!d->count)return;
    if(!tails && d->rollLeft && (compare || !d->v[1])){
        d->rollLeft=0;memset(d->voices,0,sizeof d->voices);
    }
    uint64_t performance=d->performance;
    unsigned stamp=(unsigned)performance,roles=(unsigned)(performance>>32);
    unsigned seed=stroke_seed(stamp,index,steps,tails,form);
    morph=morph_protect(grid,index,morph_step(d,seed,morph));
    int bend=morph>=0;
    if(d->cookCount){
        unsigned before=d->head;
        cook_step(d,index,step,seed,feel,late,morph);
        if(slot==SourceAccent){
            // Both drum and speech copies follow the same measured syllable.
            for(unsigned k=0;k<16 && k<d->head-before;k++){
                Voice*v=&d->voices[(d->head-1-k)%16];
                for(int j=0;j<d->cookCount;j++)if(v->c==&d->s[j] || v->c==&d->syllable[j]){
                    v->gain*=accent_limit(d->accent.natural[j],d->groupTarget);break;
                }
            }
        }
        return;
    }
    SlicePlan plan=plan_slice(d,grid,index,seed,compare,tails,morph,stamp,&d->priorSource,&d->repeatWait,form,roles);
    // Advance the original plan underneath G so its next downbeat,
    // random sequence and Q lock survive the temporary gesture.
    Phrase*fill=&d->phrase;
    int level=fill_level(d);
    int filling=fill->playing && level>0;
    int at=index%currentBar;
    if(support){
        // Let the underlying variation advance. Use just the original
        // accent here, never a shuffled donor, roll or added pickup.
        int source=grid_index(d,grid,index);
        int anchor=fill_anchor(grid,at) && d->s[source].audible;
        plan=(SlicePlan){.play=anchor,.which=source,.copies=1,.protect=1,
                         .shape=at==0?.74f:.56f};
        morph=-1;bend=0;
    }else if(filling){
        int first=at==fill->start,beat=!(at%grid.unit),group=grid_start(grid,at);
        int landing=fill->remaining==2 || (fill->pattern==2 && fill->remaining==4);
        int strong=fill->accent[at],bass=group || (beat && !(at/grid.unit%2) && !landing);
        int band=bass?0:(strong || beat || !(at&1))?1:2;
        float strength=first?1.18f:landing?1.16f:strong?1.10f:beat?.82f:(at&1)?.71f:.84f;
        if(fill->pattern==4 && !first)
            strength*=.66f+.39f*(at-fill->start+1.f)/(at-fill->start+fill->remaining);
        int donor=fill_clip(d,at,band);
        const Clip*best=d->s+d->palette.strong;
        if(strong && (d->s[donor].rms<.56f*best->rms ||
            (donor==fill->last && donor!=d->palette.strong)))donor=d->palette.strong;
        if(d->s[donor].rms<.50f*best->rms)strength*=1.12f;
        strength*=strong ? .25f+.75f*fill->balance:fill->balance;
        plan=(SlicePlan){.play=fill->hit[at],.which=donor,.copies=1,.protect=1,
            .shape=strength*level*.01f};
        morph=-1;bend=0;
    }
    int play=plan.play,shuffle=plan.shuffle,which=plan.which,style=plan.style;
    int rev=plan.rev,twice=plan.twice,shortCut=plan.shortCut,copies=plan.copies;
    int classic=style==5,spin=style==6;
    if(classic || spin)seed=mix(stamp+index*97871u);
    double protect=plan.protect,chaos=plan.chaos,human=compare || support?0:d->v[4]*.01;
    Clip*c=d->s+which;
    double loose=human*(1-.7*protect);
    int offset=(int)(loose*rnd(seed,4)*fmin(step*.10,760));
    float gain=(float)(1-loose*rnd(seed,8)*.28);
    float attackTrim=0;
    if(!tails && !bend && !compare && !filling && !support){
        Touch touch=loop_touch(grid,index,form,stamp,seed,step,human,protect);
        offset=touch.offset;gain=touch.gain;
        if(shuffle)attackTrim=borrow_trim(d,grid,index,which);
    }
    if(classic){
        offset=(int)(human*rnd(seed,4)*.09*step);
        gain=(float)(1-human*rnd(seed,8)*.35);
    }
    gain*=plan.shape;
    if(feel){
        // Avoid shifting a quiet decay into the next attack. Only existing
        // attacks receive the short timing offset of the local template.
        if(c->audible && (tails || c->weight>0 || c->map.n)){
            if(tails || !feel->period)offset+=late;
            else if(late && c->rise>=0 && !rev && !twice && !shortCut && !bend){
                // A player's original late attack and the touch knob both
                // spend the same time budget. Never delay a wash or a rest.
                int residual=late-(int)(c->rise*step);
                if(residual>=48 && residual>offset)offset=residual;
            }
        }
        if(tails)gain*=groove_weight(d,index,feel);
        else d->groupTarget*=loop_accent(d,index,slot,feel);
    }else if(slot==SourceAccent){
        float natural=accent_limit(d->accent.natural[which],d->groupTarget);
        if(tails)gain*=natural;
        else d->groupTarget*=natural;
    }
    offset=(int)fmin(offset,step*.24);
    if(play && !tails && !bend && !compare && jazz_style(slot)){
        int swing=jazz_late(c,grid,index,slot,step,d->v[3]);
        if(swing>offset)offset=swing;
    }
    // Cancel only added timing drift. The source's own lead-in stays intact.
    if(!tails && !compare && morph<5 && currentBar>0 && currentBar!=FreeSteps && index%currentBar==0)offset=0;
    if(play&&d->phrase.thin&&!spare(d,index,slot,d->phrase.thin)){play=0;twice=0;}
    if(play && filling){
        fill->last=which;fill->hits++;
        // Retain the feel of the style, but let the fill define the
        // accents and avoid moving a paired stroke towards its partner.
        if(!tails)d->groupTarget=1.f+.32f*(d->groupTarget-1.f);
        if(fill->extra[at])offset=(int)fmin(offset,.04*step);
        fill_second_hand(d,at,which,(int)ceil(d->frames),tails,gain);
    }
    if(!tails && paired){
        listen_stroke(d,grid,index,form_seed(stamp,index,form),stamp,compare,bend,play,which,gain,attackTrim,form,roles,plan);
    }
    if(play)d->v[10]=which;
    d->v[18]=twice;
    if(play && morph_gesture(style)){
        int span=(int)ceil(d->frames);
        double rate=((!tails && d->v[40])?c->len/(double)span:c->rate)*d->pitchRatio;
        offset+=morph_perform(d,style,index,seed,c,rate,gain,offset,span-offset);
    }
    if(classic || (spin && tails)){
        // In 0.1 both file types shared this exact short-voice scheduler.
        // Fade across the mode switch without stopping transport or FX.
        if(!tails){
            d->previous=d->current;d->current=(Reader){.clip=-1};
            d->joining=d->previous.clip<0?0:JOIN;
            d->previous.tail=0;
        }
        if(!play)return;
        double unit=step/copies,rate=c->rate*d->pitchRatio;
        int dur=(int)fmin((int)unit,(c->len-1)/rate);
        if(d->count==1)offset+=(int)(rnd(seed,9)*step*.18);
        for(int k=0;k<copies;k++){
            Voice*v=d->voices+(d->head++%16);
            int delay=(int)(k*unit)+offset;
            *v=(Voice){c,rev?c->len-1.:0,rev?-rate:rate,dur,0,delay,
                       (int)fmin(classic?120:160,dur/3),gain};
            if(!tails && delay+dur>d->rollLeft)d->rollLeft=delay+dur;
        }
        return;
    }
    if(!tails){
        int span=(int)ceil(d->frames);
        d->previous=d->current;
        d->current=(Reader){.clip=play?which:-1,.span=span,.delay=offset,
                            .reverse=rev,.twice=twice,.gain=gain,.attackTrim=attackTrim,.damp=plan.damp,.speed=c->len/(double)span};
        double rate=(d->v[40]?d->current.speed:c->rate)*d->pitchRatio;
        Reader*q=&d->current;
        if(spin){
            q->copies=copies;q->speed*=copies;
            if(play && shift)warp_begin(&q->warp,c->len,span/copies,q->speed*d->pitchRatio,NULL);
            d->joining=d->idx==1?0:JOIN;
            return;
        }
        q->near=!rev && !twice && !shortCut && grid_near(c->len,span,rate);
        if(play && !q->near){
            const AttackMap *map=rev||twice||shortCut?NULL:&c->map;
            warp_begin(&q->warp,c->len,span,rate,map);
            if(!bend && !d->v[40] && d->ticks!=DeckNormalTicks)q->warp.adaptive=map;
        }
        q->thin=d->phrase.thin;
        if(twice && !bend)q->release=80;
        if(play && shortCut){
            q->span=offset+((span-offset)/shortCut)*(twice?2:1);
            q->release=twice?80:240;
        }
        if(play && q->thin){
            // Where possible let the actual decay run across the boundary.
            // If another hit starts there, instead close before the cut.
            int depth=q->thin<8?q->thin+1:8;
            if(!spare(d,(index+1)%steps,slot,depth)){
                if(c->trail && !rev && !twice && !shortCut){
                    double speed=q->warp.active?q->warp.rate:q->speed;
                    int tail=(int)fmin(span*.44,c->trail/speed);
                    if(tail>=576)q->tail=tail;
                }
                if(!q->tail)q->release=(int)fmin(1200,(q->span-offset)*.27);
            }else if(!q->release && (q->warp.active || offset || rev || twice)){
                q->release=96;
            }
        }else if(play && style && !q->release && (rev || q->warp.active || style==1)){
            q->release=128;
        }
        int density=d->v[1];
        int sparse=!compare && !bend && !q->thin && (filling || support || density<100);
        q->gap=sparse && !play;
        if(sparse && play && density>0 && density_tail(d,q,span)<480 &&
           (support || (filling ? fill->remaining>1 && !fill->hit[at+1] : density_rest_next(d,index,steps,currentBar,form)))){
            // Close over the last 18 ms of the outgoing stroke, instead
            // of reversing a fragment of the previous transient into a rest.
            q->release=(int)fmin(864,(span-offset)*.24);
        }
        int contiguous=play&&d->previous.clip>=0&&(d->previous.clip+1)%d->count==which&&
            !offset&&!attackTrim&&!d->previous.delay&&!rev&&!d->previous.reverse&&!twice&&!d->previous.twice&&!d->previous.copies&&!d->previous.damp&&gain==d->previous.gain;
        d->joining=contiguous||d->idx==1?0:JOIN;
        // Catch a late press, a gap introduced by density/scatter, or a
        // control change after prediction. Only decay the last dry value.
        if(!play && (q->thin || d->previous.thin)){
            d->joining=d->previous.tail;
            if(!d->joining){
                d->settleL=d->phrase.prevL;d->settleR=d->phrase.prevR;
                d->settle=JOIN;
            }
        }
        if(play){
            d->previous.tail=0;
            if(d->previous.release)d->joining=JOIN;
        }
        if(q->gap && !d->previous.thin){
            Reader*old=&d->previous;
            int safe=density>0 ? density_tail(d,old,span):0;
            d->joining=0;
            if(safe>=JOIN){
                old->tail=safe;d->joining=safe;
            }else if(old->clip>=0 && !old->release && d->written){
                // A live knob change can invalidate a forecast. Finish
                // the last dry value without borrowing the omitted hit.
                unsigned last=(d->written-1)&4095u;
                d->settleL=d->seam[last][0];d->settleR=d->seam[last][1];
                d->settle=JOIN;
            }
            return;
        }
        if(play && d->previous.gap && !compare && !bend && !q->thin){
            // A delayed re-entry needs its fade at the actual entrance.
            // Soften an exposed mid-decay without blunting a fresh attack.
            double speed=q->warp.active?q->warp.rate:q->speed;
            int prefix=which>0?(int)(d->s[which-1].decay/speed):0;
            q->entry=(int)fmax(JOIN,fmin(prefix,fmin(864,span*.22)));
            d->joining=0;
            return;
        }
        prepare_splice(d,play,offset,compare,bend);
        return;
    }
    if(!play)return;
    // One-shots and field recordings keep their native pitch and may overlap.
    Voice*v=d->voices+((d->head++)%16);
    int maxFrames=(int)(step*3.5);
    if(shuffle&&!bend)maxFrames=(int)(maxFrames*(1-chaos*.18*rnd(seed,7)));
    if(bend && !morph_gesture(style))maxFrames=(int)(step*1.05);
    if(twice)maxFrames=((int)step-offset)/2;
    if(shortCut)maxFrames=((int)step-offset)/shortCut;
    double rate=c->rate*d->pitchRatio;
    int dur=(int)fmin(maxFrames,(c->len-1)/rate);
    int jitter=shuffle&&!twice&&!morph_gesture(style)&&d->count==1?(int)(rnd(seed,9)*step*.18):0;
    // Ease a forced voice cutoff over 22 ms. Keep the file's own
    // envelope if we can reach its end, and keep stutter edits sharp.
    int fade=d->phrase.thin?720:160;
    if(!d->phrase.thin && !bend && !twice && maxFrames*rate<c->len-1)fade=1056;
    *v=(Voice){c,rev?fmin(c->len-1.,dur*rate):0,rev?-rate:rate,dur,0,
               offset+jitter,(int)fmin(fade,dur/3),gain};
    if(twice){
        Voice*w=d->voices+((d->head++)%16);*w=*v;
        w->delay+=maxFrames;w->gain*=.73f;
    }
}
// Read imported audio at transport speed. During a jump, take the outgoing
// reader's short continuation from its original neighbour and crossfade.
static inline void read_loop(DSP*d,Reader*q,float scale,float*l,float*r){
    int age=q->age++-q->delay;if(q->clip<0||age<0)return;
    int index=q->clip;
    // Only the borrowed attack is too loud. Release the trim through
    // the latter half of the cell so the original file joins at unity,
    // even when the stretcher uses the next slice for its outgoing seam.
    if(q->attackTrim>0 && q->age<q->span){
        float left=(float)(q->span-q->age)/(q->span-q->delay);
        scale*=1.f-q->attackTrim*taper(2.f*left);
    }
    // An offset can place an entrance beyond the transport crossfade.
    // Round off that delayed edge just while thinning.
    if(q->entry && age<q->entry)scale*=taper((float)age/q->entry);
    if(q->thin && q->delay && age<120)scale*=taper(age/120.f);
    if(q->release){
        int remaining=q->span-q->age;
        if(remaining<=0)return;
        if(remaining<q->release)scale*=taper(remaining/(float)q->release);
    }
    if(q->damp>0){
        int span=q->span-q->delay;
        float decay=(float)(age-span/4)/(span-span/4);
        if(decay>0)scale*=1.f-q->damp*taper(fminf(1.f,decay));
    }
    if(q->twice){
        int span=q->span-q->delay;
        if(age>=span)return;
        play_ornament(q->twice,span,&age,&scale);
    }
    Clip*c=&d->s[index];
    if(q->copies>1 && q->warp.active){
        int span=q->span/q->copies;
        int t=age%span;
        scale*=fminf(1,fminf(t,span-t)/60.f);
        warp_read(&q->warp,c->l,c->r,c->len,span,t,q->reverse,scale*q->gain,l,r);
        return;
    }
    if(q->warp.active){
        if(q->delay)scale*=fminf(1,age/36.f);
        if(q->reverse)scale*=fminf(1.f,fminf(age,q->span-age)/88.f);
        if(q->tail && age>=q->span && index+1<d->count){
            double p=q->warp.pos;
            if(p>=c->len){p-=c->len;c++;}
            warp_mix(c->l,c->r,c->len,p,q->warp.rate,0,scale*q->gain,l,r);
            q->warp.pos+=q->warp.rate;
        }else{
            warp_read(&q->warp,c->l,c->r,c->len,q->span,age,q->reverse,scale*q->gain,l,r);
        }
        return;
    }
    double p=age*q->speed;
    if(q->copies>1){
        if(p>=c->len)p=fmod(p,c->len);
        scale*=(float)fmin(1,fmin(p,c->len-p)/q->speed/60.);
    }else if(q->reverse){
        if(p>=c->len)return;
        scale*=fminf(1.f,fminf(age,q->span-age)/88.f);
    }else if(p>=c->len){
        p-=c->len;index=(index+1)%d->count;c=&d->s[index];
        if(p>=c->len)return;
    }
    if(q->delay)scale*=fminf(1,age/36.f);
    if(q->reverse)p=fmax(0.,c->len-1.-p);
    int x=(int)p; if(x<0||x>=c->len)return;
    float frac=(float)(p-x);Clip*next=c;int y=x+1;
    if(y==c->len){y=0;next=d->s+((index+1)%d->count);}
    float g=scale*q->gain;
    if(q->near && frac!=0 && x>=7 && x+8<c->len){
        grid_read(c->l,c->r,x,frac,g,l,r);
        return;
    }
    *l+=g*(c->l[x]+frac*(next->l[y]-c->l[x]));
    *r+=g*(c->r[x]+frac*(next->r[y]-c->r[x]));
}
static inline float safe(float x){
    float a=fabsf(x);if(a<.88f)return x;
    return copysignf(.88f+.11f*((a-.88f)/(.11f+a-.88f)),x);
}
// Constrain only the added wet signal to the headroom on its own side.
// In particular, a full-scale wet transient never turns down the dry path.
static inline float return_level(float dry,float wet){
    float cap=fmaxf(0,.99f-(wet>0?dry:-dry));
    float margin=fminf(.14f,cap*.3f);
    float knee=cap-margin, excess=fabsf(wet)-knee;
    if(excess<=0)return wet;
    return copysignf(knee+margin*excess/(margin+excess),wet);
}
typedef struct {int tails,ab,printDry,focus;} DryTrack;
typedef struct {Pair loop;float strength,color;} MaterialCue;

// Consume the routed gesture once, before the next tick.
static DryTrack prepare_track(DSP*d,int tails,int ab,int command,int bpm10){
    float target=.01f*d->trackPercent;
    if(d->trackTarget!=target){
        d->trackTarget=target;
        d->trackRamp=240; // 5 ms, independent of the callback length.
        d->trackDelta=(target-d->trackLevel)/d->trackRamp;
    }
    fill_command(d,command,ab);
    int printDry=d->printTempo && d->printTempo==bpm10 && !tails && !d->cookCount &&
        !d->v[MeterRequest] && !d->v[MeterActive] &&
        (!d->v[7] || d->v[42]==MorphHalf || d->v[42]==MorphScratch || !d->v[FXMorphAmount] || !(d->trackMask&d->v[RouteMorph])) &&
        (!d->v[26] || !(d->trackMask&d->v[RouteThin])) &&
        d->v[1]==100 && !d->v[2] && !d->v[3] && !d->v[4] && !d->v[15] && !d->v[39];
    return (DryTrack){tails,ab,printDry,!ab && d->focusEnabled};
}
// Preserve either solo signal exactly. For coincident peaks compress only
// the excess above the louder signal or .88, whichever is higher.
static inline float sum_tracks(float a,float b){
    float sum=a+b;
    if(fabsf(sum)<=.88f)return sum;
    float knee=fmaxf(.88f,fmaxf(fabsf(a),fabsf(b)));
    float excess=fabsf(sum)-knee;
    if(excess<=0)return sum;
    float margin=fmaxf(0,.99f-knee);
    return copysignf(knee+margin*(excess/(margin+excess)),sum);
}
static inline Pair dry_frame(DSP*d,DryTrack track,MaterialCue*cue){
    int tails=track.tails,ab=track.ab,printDry=track.printDry && d->ticks==DeckNormalTicks;
    d->frames--;
    if(d->trackRamp){
        if(--d->trackRamp)d->trackLevel+=d->trackDelta;
        else d->trackLevel=d->trackTarget;
    }
    float a=0,b=0;
    if(!tails){
        float blend=1;
        if(d->spliceLeft>0){
            int k=d->splice-d->spliceLeft;
            float weight=taper((float)d->spliceLeft/d->splice);
            // With a late entrance the incoming fade starts at that
            // entrance. The old voice is already decaying at that point.
            if(d->spliceDuck>0){
                blend=taper((float)(k-d->current.delay)/d->spliceIn);
                weight*=1.f-d->spliceDuck*blend;
            }else blend=taper(1.f-(float)d->spliceLeft/d->spliceIn);
            if(d->continuation){
                read_loop(d,&d->previous,weight,&a,&b);
            }else{
                unsigned back=(d->written-1u-2u*(unsigned)k)&4095u;
                a=weight*d->seam[back][0];b=weight*d->seam[back][1];
            }
            d->spliceLeft--;
        }else if(d->joining>0){
            int length=d->previous.tail?d->previous.tail:JOIN;
            float x=(float)(d->joining--)/length;
            if(d->current.gap && d->previous.tail)x=fminf(1.f,x*1.32f);
            float out=x*x*(3-2*x);blend=1-out;
            read_loop(d,&d->previous,out,&a,&b);
        }
        read_loop(d,&d->current,blend,&a,&b);
        if(d->settle){
            float w=taper((float)d->settle--/JOIN);
            a+=d->settleL*w;b+=d->settleR*w;
        }
    }
    int cued=0;
    if(tails || d->rollLeft>0)for(int j=0;j<16;j++){
        Voice*v=d->voices+j;if(v->left<=0)continue;
        if(v->delay>0){v->delay--;continue;}
        Clip*c=v->c;
        int x=(int)v->pos;if(x<0||x>=c->len){v->left=0;continue;}
        // One-shot and Quick Cook voices already have an exact attack,
        // including swing and any delay. No hit is scheduled for a rest.
        if(cue && tails && !cued && !v->age && c->peak>.0001f && v->gain>0){
            // Preserve each track's first-hit priority for simultaneous
            // voices, then choose the louder attack across the two tracks.
            cued=1;
            float strength=fminf(1.f,c->peak*v->gain*1.9f*d->groupTarget);
            if(strength>cue->strength){cue->strength=strength;cue->color=c->color;}
        }
        float t=v->pos-x;int y=x+1<c->len?x+1:x;
        float env=fminf(1,fminf(v->age/24.f,v->left/(float)(v->fade+1)));
        float g=env*v->gain;
        a+=g*(c->l[x]+t*(c->l[y]-c->l[x]));b+=g*(c->r[x]+t*(c->r[y]-c->r[x]));
        v->pos+=v->rate;v->age++;v->left--;
    }
    if(!tails){
        unsigned j=d->written++&4095u;
        d->seam[j][0]=a;d->seam[j][1]=b;
    }
    if(d->rollLeft>0)d->rollLeft--;
    // Smooth gain on the drum only. A comparison bypasses the re-accent.
    d->groupGain+=.017f*(d->groupTarget-d->groupGain);
    if(fabsf(d->groupTarget-d->groupGain)<.00001f)d->groupGain=d->groupTarget;
    if(!ab && d->groupGain!=1){a*=d->groupGain;b*=d->groupGain;}
    if(d->focus.band)focus_process(&d->focus,track.focus,&a,&b);
    if(!printDry || fabsf(a)>.99f || fabsf(b)>.99f){a=safe(a);b=safe(b);}
    // Like one-shots, loop attacks drive Quick Cook before the lane fader.
    // G is now part of the rhythm. The wet returns never feed back in.
    if(cue && !tails){cue->loop.l+=a;cue->loop.r+=b;}
    phrase_observe(d,a,b);
    // Insert after the dry scheduler but before the lane fader and common
    // sends. The material detector and phrase recorder keep their own dry
    // input. Muting still silences a resonant tail at the end of its ramp.
    float dryL=a,dryR=b;
    eq_process(&d->eq,&a,&b);
    // Use the available headroom for boosts, leaving a neutral lane exact.
    if(a!=dryL && fabsf(a)>.85f)a=dryL+return_level(dryL,a-dryL);
    if(b!=dryR && fabsf(b)>.85f)b=dryR+return_level(dryR,b-dryR);
    dj_process(&d->dj,&a,&b);
    return (Pair){a,b};  // Apply the current fader after the moving head.
}
// The two tracks and post-sum returns are separate stereo signals. Each
// process runs exactly once. Track-local inserts run before shared inserts,
// in room / EQ / compressor order within each section.
static inline Pair pair_sum(Pair a,Pair b){
    return (Pair){sum_tracks(a.l,b.l),sum_tracks(a.r,b.r)};
}
static inline Pair pair_return(Pair dry,Pair wet){
    dry.l+=return_level(dry.l,wet.l);dry.r+=return_level(dry.r,wet.r);
    return dry;
}
static inline void route_room(DSP*d,Pair*in,float amount,int bypass){
    FXBus*fx=&d->fx;
    float earlyL=0,earlyR=0;
    stereo_run(&d->master,bypass?0:amount,bypass?0:in->l,bypass?0:in->r,&earlyL,&earlyR);
    float width=fx_next(&fx->width),color=fx_next(&fx->roomTone);
    earlyL=fx_lean(earlyL,fx->roomFilter,color);
    earlyR=fx_lean(earlyR,fx->roomFilter+1,color);
    if(width!=1.f){
        float side=(earlyL-earlyR)*.5f*(width-1.f);
        earlyL+=side;earlyR-=side;
    }
    if(!bypass && (earlyL!=0 || earlyR!=0)){
        in->l+=return_level(in->l,earlyL);in->r+=return_level(in->r,earlyR);
    }
}
static inline void route_glue(DSP*d,Pair*in,float target){
    FXBus*fx=&d->fx;
    float dl,dr;
    glue_delta(d->glue,in->l,in->r,target,fx_next(&fx->attack),fx_next(&fx->strength),&dl,&dr);
    if(dl)in->l+=dl;
    if(dr)in->r+=dr;
}
// A route change drops a pending gesture without looping it on the other lane.
static inline int fill_route(DSP*d,int command,int owner,int lane){
    if(owner==lane)return command;
    return d->phrase.playing || d->phrase.queued || d->phrase.blank || (command&2)?2:0;
}
#include "UnisonAnswer.h"
void sprout_run(DSP*d,int n,float*l,float*r){
    if(n<=0)return;
    DSP*other=d->partner;
    if(other)follow_transport(other,d);
    float target=.01f*d->v[5];int tails=d->v[11];
    int otherTails=other?other->v[11]:1;
    // Comparison restores original loops only. A one-shot track retains
    // its pattern, while the common effects and overlays are bypassed.
    int ab=d->v[13] && (!tails || !otherTails);
    LiveState*live=&d->live;
    double host=live_host(live);
    live_sync(live,ab);
    dub_sync(&live->dub,ab);
    loop_sync(d);
    material_quiet(&live->dub);
    DubPreview*preview=audition_sync(&d->audition);
    int releasing=preview && preview->release;
    unsigned liveEpoch=live->rendering;
    int command=atomic_exchange(&d->v[28],0);
    int h=atomic_fetch_and(&d->v[ResonateGate],Down);
    int hRoute=d->v[RouteResonate];
    ResState*res=&d->resonance;
    ResPatch liveTone=res_unpack(d->resCurrent);
    ResPatch hTone=h==Edge?res_unpack(d->resPress):liveTone;
    if(ab){
        if(res->route)memset(res,0,sizeof *res);
        h=0;
    }else{
        res_controls(res,liveTone);
        if(hRoute!=res->route)res->harmony=(ResHarmony){0};
        for(int i=0;i<2;i++){
            ResLane*q=res->lane+i;
            if(!(hRoute&(1<<i))){
                q->grace=q->armed=q->hasNote=0;
                q->music.key=0;
            }else if(h==Edge){
                // Retain a short tap and its digit even between callbacks.
                q->grace=192;q->pending=hTone;
            }
        }
        res->route=hRoute;
    }
    int e=atomic_fetch_and(&d->v[14],Down);
    int rv=atomic_fetch_and(&d->v[19],Down);
    int freeze=atomic_fetch_and(&d->v[34],Down);
    int cut=atomic_fetch_and(&d->v[21],Down);
    int ge=atomic_fetch_and(&d->v[24],Down);
    int gd=atomic_fetch_and(&d->v[25],Down);
    int bpm10=d->v[0];
    // Snapshot once per callback. Existing delay/room returns decay
    // naturally; a live repatch never reopens the device or clears the take.
    int route[RouteLast-RouteThin+1];
    int changed=0;
    for(int i=0;i<=RouteLast-RouteThin;i++){
        int dest=d->v[RouteThin+i];route[i]=dest;
        if(!d->firstRoute && dest!=d->lastRoute[i]){
            // Close the direct and captured input gates together, including
            // any pending throw. Previously committed returns keep ringing.
            if(RouteThin+i==RouteEcho){
                echo_repatch(&d->echo);echo_repatch(&d->capturedEcho);
                d->waitingEcho=0;
            }
            if(RouteThin+i==RouteSpace){
                space_repatch(&d->space);space_repatch(&d->capturedSpace);
                d->waitingRoom=0;
            }
            if(RouteThin+i==RouteOnward){
                echo_repatch(&d->capturedEcho);space_repatch(&d->capturedSpace);
                d->waitingEcho=d->waitingRoom=0;
                // Suppress residual converter samples when an idle F/V pad
                // is moved to a silent lane. Never interrupt a held capture.
                d->awaitOnwardInput=cuts_stage(d->hold)==0 && freeze_stage(d->hold)==0 && !freeze_meter(d->hold);
            }
            if(RouteThin+i==RouteEQ)memset(&d->fx.eq,0,sizeof d->fx.eq);
            if(RouteThin+i==RouteGlue)glue_reset(d->glue);
            // Editing an idle patch must leave a currently playing dry hit
            // sample-exact. Only bridge effects that are actually sounding.
            switch(RouteThin+i){
            case RouteMorph:changed|=d->scratch.motion.fade>0;break;
            case RouteReply:changed|=d->phrase.playing || (other && other->phrase.playing);break;
            case RouteUnison:changed|=d->duo.selected || d->duo.tail;break;
            case RouteOnward:changed|=freeze_dry(d->hold)!=1.f || freeze_meter(d->hold)>0;break;
            case RouteEcho:changed|=d->echo.meter>0 || d->capturedEcho.meter>0;break;
            case RouteSpace:changed|=d->space.meter>0 || d->capturedSpace.meter>0;break;
            case RouteRoom:changed|=d->master.active;break;
            case RouteEQ:changed|=d->fx.band[0].value!=0 || d->fx.band[1].value!=0 || d->fx.band[2].value!=0;break;
            case RouteGlue:changed|=d->glueTarget>0;break;
            }
        }
        d->lastRoute[i]=dest;
    }
    d->firstRoute=0;
    int reply=route[RouteReply-RouteThin],unison=route[RouteUnison-RouteThin];
    int onward=route[RouteOnward-RouteThin],echoDest=route[RouteEcho-RouteThin],spaceDest=route[RouteSpace-RouteThin];
    int roomDest=route[RouteRoom-RouteThin],eqDest=route[RouteEQ-RouteThin],glueDest=route[RouteGlue-RouteThin];
    // A mixed F/V return cannot be separated after capture. For disjoint
    // targets or a narrower E/D assignment, send that lane's dry source.
    int split=!ab && (onward!=RouteBoth || echoDest!=RouteBoth || spaceDest!=RouteBoth ||
                       roomDest!=RouteBoth || eqDest!=RouteBoth || glueDest!=RouteBoth);
    int absentCapture=!other && onward==RouteB;
    EchoPatch currentE=echo_patch(d->v);
    EchoPatch directE=e==Edge?echo_unpack(d->echoPress[0]):currentE;
    if(ge&Edge)d->queuedEcho=echo_unpack(d->echoPress[1]);
    EchoPatch capturedE=(!(ge&Down) && (d->waitingEcho || (ge&Edge)))?d->queuedEcho:currentE;
    if(absentCapture || (echoDest&onward)!=onward){
        if(!e && ge)directE=capturedE;
        e|=ge;ge=0;d->waitingEcho=0;
    }
    SpacePatch currentD=space_patch(d->v);
    SpacePatch directD=rv==Edge?space_unpack(d->spacePress[0]):currentD;
    if(gd&Edge)d->queuedSpace=space_unpack(d->spacePress[1]);
    SpacePatch capturedD=(!(gd&Down) && (d->waitingRoom || (gd&Edge)))?d->queuedSpace:currentD;
    if(absentCapture || (spaceDest&onward)!=onward){
        if(!rv && gd)directD=capturedD;
        rv|=gd;gd=0;d->waitingRoom=0;
    }
    int owner=fill_owner(d,other,reply,command);
    DSP*performer=owner==RouteA?d:other;
    // A quick digit tap can end between buffers, before the chosen beat.
    // Read the complete triple together and only on the designated lane.
    unsigned fillPreview=0;
    if(command || (performer && (performer->phrase.queued || performer->phrase.playing)))
        fillPreview=atomic_exchange(&d->fillPreview,0);
    DryTrack primary=prepare_track(d,tails,ab,fill_route(d,command,owner,RouteA),bpm10);
    DryTrack secondary={0};
    if(other)secondary=prepare_track(other,otherTails,ab,fill_route(other,command,owner,RouteB),bpm10);
    if(fillPreview && performer && (performer->phrase.queued || performer->phrase.playing))
        performer->phrase.preset=fillPreview;
    eq_target(&d->eq,ab,0);
    if(other)eq_target(&other->eq,ab,0);
    dj_target(&d->dj,d->djControl,ab,0);
    if(other)dj_target(&other->dj,other->djControl,ab,0);
    Material*material=&live->dub.material;
    int hasMaterial=!ab && (dub_materials(live->dub.stack) || material->preview);
    int hitGap=(int)fmin(8400.,fmax(3936.,.96*720000./fmax(400,bpm10)));
    duo_route(&d->duo,other?unison:RouteA,other?other->v[39]:0);
    int unisonMode=duo_control(&d->duo);
    DSP*conductor=other && unison==RouteB ? other:d;
    int absentU=!other && unison==RouteB;
    float mixTarget=.01f*material->mix;
    d->drivesMaterial=hasMaterial && mixTarget>0;
    if(other)other->drivesMaterial=d->drivesMaterial;
    float soloTarget=hasMaterial && !material->paused && material->solo && mixTarget>0 ? 1.f:0.f;
    int controls[PedalSlots];
    unsigned sequence=atomic_load(&d->panelSequence);
    // Stable buffers need no panel copy, dB conversion or parameter
    // packet. Tempo, presses and releases still update per sample.
    if(!(sequence&1) && sequence!=d->appliedPanel){
        for(int i=0;i<PedalSlots;i++)controls[i]=d->v[PedalKey+i];
        if(sequence==atomic_load(&d->panelSequence)){
            freeze_controls(d->hold,controls);
            d->appliedPanel=sequence;
        }
    }
    float masterLevel=fminf(1,fmaxf(0,d->v[RoomKey]*.01f));
    float glueTarget=d->glueTarget;
    if(ab)glue_reset(d->glue);
    FXBus*fx=&d->fx;
    fx_controls(fx,d->v,0);
    if(ab)memset(&fx->eq,0,sizeof fx->eq);
    int scratchRoute=route[RouteMorph-RouteThin];
    int model=(!ab && d->v[7]==2)?d->v[42]:-1;
    int deckMode=model==MorphScratch?DeckScratch:model==MorphHalf?DeckHalf:DeckLive;
    int scratchAmount=deckMode?d->v[FXMorphAmount]:0;
    // A+B uses a single drum clock. A second meter, U or the phrase
    // must not compete with that clock for the same moving needle.
    int audibleA=(scratchRoute&RouteA) && d->trackPercent && d->v[1] && d->count;
    int audibleB=(scratchRoute&RouteB) && other && other->trackPercent && other->v[1] && other->count;
    int leader=audibleA?RouteA:audibleB?RouteB:0;
    DSP*clock=(other && (scratchRoute==RouteB || (scratchRoute==RouteBoth && !d->trackPercent)))?other:d;
    if((deckMode==DeckScratch || deckMode==DeckHalf) && leader)clock=leader==RouteA?d:other;
    echo_controls(&d->echo,bpm10,directE,e);
    echo_controls(&d->capturedEcho,bpm10,capturedE,ge||d->waitingEcho);
    for(int f=0;f<n;f++){
        int tickA=d->frames<=0,tickB=other && other->frames<=0;
        if(tickA || tickB){
            double now=host+(double)f/SR;
            if(other && f)follow_transport(other,d);
            int morph=!ab && d->v[7]==2 && d->v[FXMorphAmount]?d->v[42]:-1;
            if(morph==MorphHalf || morph==MorphScratch)morph=-1;
            int lanes=d->v[RouteMorph];
            if(other){
                if(tickA)listen_finish(d);
                if(tickB)listen_finish(other);
            }
            double debt=tickA?d->frames:other->frames;
            TrackTick aTick={0},bTick={0};
            if(tickA)aTick=begin_tick(d,now,NULL,0,ab,lanes&RouteA?morph:-1);
            if(other){
                // Reunite linked meters when both speeds are equal again.
                if(tickA && !tickB && d->meterLinked && !d->home.period && !other->home.period && other->ticks==d->ticks &&
                   other->requestedTicks==d->ticks && aTick.currentBar>0 && !(aTick.index%aTick.currentBar)){
                    listen_finish(other);
                    other->frames=debt;other->gridTick=d->gridTick-other->ticks;
                    tickB=1;
                }
                if(tickB)bTick=begin_tick(other,now,d,tickA,ab,lanes&RouteB?morph:-1);
                // Use one fractional sample origin. The other deck owes
                // exactly this many ticks, even during a tempo change.
                if(tickA!=tickB && !(d->freeFrames && !d->v[MeterActive])){
                    DSP*fired=tickA?d:other,*waiting=tickA?other:d;
                    int64_t left=waiting->gridTick+waiting->ticks-fired->gridTick;
                    if(left>0 && left<=waiting->ticks){
                        waiting->frames=debt+left*(fired->stepFrames/fired->ticks);
                        double rounded=round(waiting->frames);
                        if(fabs(waiting->frames-rounded)<1e-8)waiting->frames=rounded;
                    }
                }
                if(d->gridTick+d->ticks==other->gridTick+other->ticks)other->frames=d->frames;
                int duet=reply==RouteBoth && !ab && performer->phrase.playing &&
                    fill_level(performer)>0 && fill_available(other) && fill_available(d);
                if(duet)d->lastFill=owner;
                if(d->phrase.playing || other->phrase.playing)d->plainSteps=0;
                else if(tickA && d->plainSteps<=BarSteps)d->plainSteps++;
                if(tickA)play_tick(d,aTick,1,duet && owner==RouteB);
                if(tickB)play_tick(other,bTick,1,duet && owner==RouteA);
                if(tickA && tickB && !ab && morph<0 && !d->phrase.playing && !other->phrase.playing)
                    balance_pair(d,other);
            }else play_tick(d,aTick,0,0);
            if(conductor==d?tickA:tickB){
                int bar=conductor->v[31];
                int phase=bar>0 ? conductor->v[9]%bar:0;
                duo_launch(&d->duo,phase,bar,conductor->stepFrames,d->pitchRatio,ab||absentU,conductor->frames);
                if(!ab && !absentU)answer_tick(d,other,conductor,unisonMode,mixTarget,d->v[FXDrum]);
            }
            int followU=deckMode==DeckScratch && scratchRoute==RouteBoth &&
                duo_has_kit(&d->duo,unisonMode,mixTarget,d->v[FXDrum]);
            DSP*needle=followU?conductor:clock;
            if(needle==d?tickA:tickB)scratch_clock(&d->scratch,needle);
            if(tickA)res_clock(res->lane,d->v[31],d->v[9],d->phrase.unit,d->groupMask,d->stepFrames);
            if(tickB)res_clock(res->lane+1,other->v[31],other->v[9],other->phrase.unit,other->groupMask,other->stepFrames);
            if(tickA)publish_cursor(d,d->rendered+f,&d->duo);
            if(tickB)publish_cursor(other,d->rendered+f,conductor==other?&d->duo:&other->duo);
        }
        if(material->cooldown>0)material->cooldown--;
        if(hasMaterial){
            if(material->age<SR*8)material->age++;
            if(material->longAge<SR*12)material->longAge++;
        }
        MaterialCue cue={0};
        Pair src[4]={0};
        ScratchFrame deck={0};
        deck.a=dry_frame(d,primary,hasMaterial?&cue:NULL);
        if(other)deck.b=dry_frame(other,secondary,hasMaterial?&cue:NULL);
        float gainA=d->trackLevel,gainB=other?other->trackLevel:0;
        src[RouteA]=scratch_scale(deck.a,gainA);
        src[RouteB]=scratch_scale(deck.b,gainB);
        float drumPeak=leader?scratch_peak(src[leader]):0;
        if(hasMaterial){
            if(cue.strength>0)material_hit(d,cue.strength,cue.color,hitGap);
            if(!tails || !otherTails)material_loop(d,cue.loop.l,cue.loop.r,hitGap);
        }
        // Complete the short ramps even when no syllable is sounding.
        fx_next(&live->dub.gain[0]);fx_next(&live->dub.gain[1]);
        float overlay=0,voice=0,side=0;
        material->wet+=(mixTarget-material->wet)*.008f;
        // At unity a Float increment can round to zero when the error
        // falls below half an ULP divided by .008 (about 3.73e-6).
        if(fabsf(mixTarget-material->wet)<.000005f)material->wet=mixTarget;
        if(!ab && (live->target || live->count || live->dub.count)){
            overlay=dub_next(&live->dub,&side);
            voice=live_next(live);
        }
        Pair common={voice+overlay+side,voice+overlay-side};
        // Keep clocks, faders and independent recording paths running.
        // U enters once on its assigned bus after the background fade.
        int wasUnison=d->duo.selected;
        Pair base=unison==RouteBoth?pair_sum(src[RouteA],src[RouteB]):src[unison];
        float kitLevel=fx_next(&fx->drum);
        float originalGain=duo_background(&d->duo,src,&common,voice,overlay,side,
                                          unisonMode,ab||absentU,mixTarget,kitLevel);
        gainA*=originalGain;gainB*=originalGain;
        Pair added=duo_render(&d->duo,base,mixTarget,unisonMode,ab||absentU,fx_next(&fx->voice),kitLevel);
        if(added.l || added.r){
            if(unison==RouteBoth)common=pair_return(common,added);
            else src[unison]=pair_return(src[unison],added);
        }
        src[RouteBoth]=pair_sum(src[RouteA],src[RouteB]);
        if(common.l || common.r)src[RouteBoth]=pair_return(src[RouteBoth],common);
        // Phrase playback keeps its original exclusivity with U. Only
        // the actual launch, never a queued press, can mute that send.
        Pair phrase=loop_render(d->loop,d->rendered+f,d->duo.selected || ab);
        if(d->duo.selected || ab)phrase=(Pair){0};
        if(ab)d->loopFade=0;
        else if(wasUnison!=d->duo.selected){
            d->loopFrom=d->loopLast;
            d->loopFade=192;
        }
        if(d->loopFade){
            float g=taper(d->loopFade--/192.f);
            phrase.l+=(d->loopFrom.l-phrase.l)*g;
            phrase.r+=(d->loopFrom.r-phrase.r)*g;
        }
        d->loopLast=phrase;
        int havePhrase=phrase.l!=0 || phrase.r!=0;
        if(havePhrase)src[RouteBoth]=pair_return(src[RouteBoth],phrase);
        // C9 and C0 move the dry read head, including the common Quick Cook
        // path on A+B. A single-lane patch leaves that common path alone.
        int duoSource=(d->duo.selected || d->duo.tail)?unison:0;
        if(duoSource==RouteA){deck.a=src[RouteA];gainA=1;}
        if(duoSource==RouteB){deck.b=src[RouteB];gainB=1;}
        deck.common=common;
        deck.phrase=phrase;
        int source=duoSource | (ab<<2) | ((mixTarget>0)<<3) | ((d->loop->live && d->loop->target>0)<<4);
        // A strict U performance is the audible source, including
        // shared A+B cues. Hidden groove hits must not steer the needle.
        float peak=leader && originalGain>0 ? drumPeak*originalGain:scratch_peak(src[scratchRoute]);
        if(scratch_read(&d->scratch,&deck,source,scratchRoute,deckMode,scratchAmount,peak)){
            if(scratchRoute&RouteA)src[RouteA]=scratch_scale(deck.a,gainA);
            if(scratchRoute&RouteB)src[RouteB]=scratch_scale(deck.b,gainB);
            common=deck.common;phrase=deck.phrase;
            havePhrase=phrase.l!=0 || phrase.r!=0;
            src[RouteBoth]=pair_sum(src[RouteA],src[RouteB]);
            if(common.l || common.r)src[RouteBoth]=pair_return(src[RouteBoth],common);
            if(havePhrase)src[RouteBoth]=pair_return(src[RouteBoth],phrase);
        }
        float open=fx_next(&fx->open),distance=fx_next(&fx->distance);
        float spaceLevel=fx_next(&fx->spaceLevel),spaceTone=fx_next(&fx->spaceTone);
        // Parallel wet paths share only the dry source and the output safety knee.
        // Consume sub-buffer taps for exactly one frame, regardless of I/O size.
        Pair echo=echo_process(&d->echo,src[echoDest].l,src[echoDest].r,!ab && ((e&Down)||(!f&&(e&Edge))));
        float roomL,roomR;
        space_process(&d->space,!ab && ((rv&Down)||(!f&&(rv&Edge))),.96f*src[spaceDest].l,.96f*src[spaceDest].r,&roomL,&roomR,directD,bpm10,open,distance,spaceTone,spaceLevel);
        float gL,gR,haloL,haloR;
        freeze_run(d->hold,src[onward].l,src[onward].r,f?cut&Down:cut,f?freeze&Down:freeze,ab||absentCapture,bpm10,&gL,&gR);
        if(d->awaitOnwardInput){
            if(src[onward].l!=0 || src[onward].r!=0)d->awaitOnwardInput=0;
            else gL=gR=0;
        }
        // Queue short throws until the first Glitch or Freeze arrives.
        int ice=freeze_stage(d->hold),slice=cuts_stage(d->hold);
        int active=ice>=2 || slice>=2;
        if(!f && ((freeze|cut)&Edge))d->waitingRoom=d->waitingEcho=0;
        if(!f && (ge&Edge))d->waitingEcho=1;
        if(!f && (gd&Edge))d->waitingRoom=1;
        int gateE=!ab && active && ((ge&Down)||d->waitingEcho);
        int gateD=!ab && active && ((gd&Down)||d->waitingRoom);
        if(active || (ice!=1 && slice!=1))d->waitingRoom=d->waitingEcho=0;
        Pair bounced=echo_process(&d->capturedEcho,gL*1.32f,gR*1.32f,gateE);
        space_process(&d->capturedSpace,gateD,1.63f*gL,1.63f*gR,&haloL,&haloR,capturedD,bpm10,open,distance,spaceTone,spaceLevel);
        Pair wet[4]={0};
        float dryGain=1.f;
        if(!ab){
            dryGain=freeze_dry(d->hold);
            wet[echoDest]=echo;
            wet[spaceDest].l+=roomL;wet[spaceDest].r+=roomR;
            wet[onward].l+=gL*SPROUT_ONWARD_RETURN;wet[onward].r+=gR*SPROUT_ONWARD_RETURN;
            wet[echoDest].l+=bounced.l;wet[echoDest].r+=bounced.r;
            wet[spaceDest].l+=haloL;wet[spaceDest].r+=haloR;
            // A separate detector on each audible lane follows its own
            // swing and speed. Keep shared overlays and FX tails out.
            for(int i=0;i<(other?2:1);i++){
                ResLane*q=res->lane+i;
                ResLane*peer=other && hRoute==RouteBoth ? res->lane+(1-i):NULL;
                int lane=1<<i;
                res_listen(res,q,peer,src[lane],i,hTone,(h&Down) && (hRoute&lane));
                if(q->ringing){
                    Pair ringing=res_render(q);
                    int bus=split?lane:RouteBoth;
                    wet[bus].l+=ringing.l;wet[bus].r+=ringing.r;
                }
            }
        }
        Pair sum=src[RouteBoth];
        if(split){
            // F/V dry mute applies before adding any independent returns.
            // In the split graph each dry source passes through it once.
            for(int lane=RouteA;lane<=RouteB;lane++){
                if(lane&onward)src[lane]=scratch_scale(src[lane],dryGain);
                if(wet[lane].l!=0 || wet[lane].r!=0)src[lane]=pair_return(src[lane],wet[lane]);
            }
            if(roomDest!=RouteBoth)route_room(d,src+roomDest,masterLevel,0);
            if(eqDest!=RouteBoth)fx_eq(fx,&src[eqDest].l,&src[eqDest].r);
            if(glueDest!=RouteBoth)route_glue(d,src+glueDest,glueTarget);
            sum=other ? pair_sum(src[RouteA],src[RouteB]):src[RouteA];
            float sharedGain=onward==RouteBoth?dryGain:1.f;
            if(common.l || common.r)sum=pair_return(sum,scratch_scale(common,sharedGain));
            if(havePhrase)sum=pair_return(sum,scratch_scale(phrase,sharedGain));
        }else if(!ab){
            sum=scratch_scale(sum,dryGain);
        }
        if(!ab)sum=pair_return(sum,wet[RouteBoth]);
        if(ab || roomDest==RouteBoth)route_room(d,&sum,masterLevel,ab);
        if(!ab){
            if(eqDest==RouteBoth)fx_eq(fx,&sum.l,&sum.r);
            if(glueDest==RouteBoth)route_glue(d,&sum,glueTarget);
        }
        // Constant-cost 5 ms de-click on live routing changes. The
        // correction decays from the preceding frame to zero, not silence.
        if(ab)d->routeFade=0;
        else if(!f && changed){
            d->routeOffset=(Pair){d->routeLast.l-sum.l,d->routeLast.r-sum.r};
            d->routeFade=240;
        }
        if(d->routeFade){
            float scale=taper(d->routeFade--/240.f);
            sum=pair_return(sum,(Pair){d->routeOffset.l*scale,d->routeOffset.r*scale});
        }
        d->routeLast=sum;
        float a=sum.l,b=sum.r;
        if(d->writing>=0){
            Take*t=d->take+d->writing;
            if(t->frames<d->capacity){int k=t->frames++*2;t->samples[k]=a;t->samples[k+1]=b;}
        }
        if(d->frames<=0 && ++d->barPos>=d->captureSteps){d->barPos=0;commit(d);}
        // Solo affects monitoring only. A saved take remains the full mix.
        if(soloTarget || material->monitor){
            material->monitor+=.008f*(soloTarget-material->monitor);
            if(fabsf(soloTarget-material->monitor)<.000005f)material->monitor=soloTarget;
            float left=safe(overlay+side),right=safe(overlay-side);
            if(material->monitor==1.f){a=left;b=right;}
            else{a+=(left-a)*material->monitor;b+=(right-b)*material->monitor;}
        }
        if(preview)audition_sample(preview,&a,&b,releasing);
        d->level+=.006f*(target-d->level);
        l[f]=a*d->level;r[f]=b*d->level;
    }
    // Publish once per block. The UI never reads the render thread's voices.
    int holding=0;
    if(hasMaterial && mixTarget>0)for(int i=0;i<live->dub.count;i++){
        DubReader*r=live->dub.voice+i;
        if(r->hold && !r->release && live->dub.gain[r->slot->group].value>0){
            holding=1;break;
        }
    }
    atomic_store_explicit(&material->holding,holding,memory_order_relaxed);
    loop_progress(d->loop,d->rendered+n-1);
    d->rendered+=n;
    live_publish(live,l,r,n,host+(double)n/SR,liveEpoch);
    d->v[33]=d->phrase.hits;
    if(other)other->v[33]=other->phrase.hits;
    d->v[22]=cuts_stage(d->hold);d->v[23]=freeze_meter(d->hold);d->v[41]=cuts_count(d->hold);
    d->v[35]=freeze_stage(d->hold);d->v[36]=freeze_meter(d->hold);
    d->v[17]=(d->space.instant || d->capturedSpace.instant)?100:(int)(fmaxf(d->space.width,d->capturedSpace.width)*100+.5f);
    d->v[16]=(int)fminf(100.f,400.f*fmaxf(d->echo.meter,d->capturedEcho.meter));
    d->v[20]=(int)fminf(100.f,400.f*fmaxf(d->space.meter,d->capturedSpace.meter));
}
