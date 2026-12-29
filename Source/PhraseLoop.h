#pragma once
// A phrase keeps its own recorded stereo timing. Source analysis and all
// ownership changes are done off the sample path. One writer, one renderer.
enum { LoopMarks=256, LoopCells=48, LoopEnabled=1<<28, LoopFade=144 };
typedef struct LoopTake {
    struct LoopTake*next;
    double rate;
    int frames,bars,count,joinFrames,memory;
    int attack[LoopMarks],onset[LoopMarks],offset[LoopMarks];
    float prominence[LoopMarks];
    float pcm[];
} LoopTake;
typedef struct {
    int cell,start,length,age,play,release,sound,handle;
    int blend,back,delay,pickup;
} LoopVoice;
// Keep a short history of linear source runs. A scheduled slice may change
// several times within one transport tick, ahead of the speakers.
enum { LoopViews=512 };
typedef struct {
    _Atomic uint64_t serial;
    _Atomic int64_t frame;
    _Atomic int active;
    _Atomic float start,end,position,phase,readStep,clockStep,second;
    _Atomic int dual;
} LoopView;
typedef struct {
    int left,right,a,b,repeat,reverse,slow;
} PhraseSlice;
typedef struct {
    int mode,needPlan,started,bridge,first,valid,last;
    unsigned lap;
    PhraseSlice slice[8];
    float pos,second,lo,hi;
    Pair lastOut,from;
} PhraseMotion;
typedef struct PhraseLoop {
    _Atomic(LoopTake*) pending,retired;
    LoopTake*active;
    _Atomic uint64_t controls;
    _Atomic int loaded,running;
    _Atomic float phase;
    LoopView views[LoopViews];
    _Atomic uint64_t viewSerial;
    _Atomic int64_t latest;
    // The renderer owns everything below this line.
    int viewDirty,viewState;
    uint64_t settings;
    unsigned seed,turn;
    int live,bar,first,last,cells,strongest,pulse,span,next,edge[LoopCells+1];
    int grid[LoopCells+1],lead[LoopCells+1],ring[LoopCells],joinFrames;
    double step;
    float accent[LoopCells],gain,target;
    LoopVoice voice,outgoing;
    int overlap,overlapSize,enter,bridgeSize;
    int previous,bridge,gap;
    Pair output,offset;
    PhraseMotion motion;
} PhraseLoop;
#include "PhraseCosmos.h"

// A clear is also a publication. A static marker has no allocation failure.
static LoopTake loopEmpty;
static void loop_free(LoopTake*t){
    while(t && t!=&loopEmpty){LoopTake*next=t->next;free(t);t=next;}
}
static void loop_dispose(PhraseLoop*b){
    if(!b)return;
    loop_free(b->pending);loop_free(b->retired);loop_free(b->active);free(b);
}
static void loop_publish(PhraseLoop*b,LoopTake*t){
    loop_free(atomic_exchange(&b->pending,t));
    b->loaded=t!=&loopEmpty;
    loop_free(atomic_exchange(&b->retired,NULL));
}
static void loop_install(PhraseLoop*b,LoopTake*t){
    LoopTake*old=b->active;
    b->active=t==&loopEmpty?NULL:t;
    b->motion=(PhraseMotion){.lastOut=b->motion.lastOut};
    b->joinFrames=b->active?t->joinFrames:0;
    b->viewSerial=0;b->viewDirty=1;
    b->live=b->running=0;
    b->previous=-1;b->overlap=b->enter=0;
    if(old){
        // The writer can only remove the current retired list, so a
        // failed exchange means the producer has already collected it.
        old->next=b->retired;
        if(!atomic_compare_exchange_strong(&b->retired,&old->next,old)){
            old->next=NULL;b->retired=old;
        }
    }
}
static unsigned loop_percent(int value){return value<0?0:value>100?100:(unsigned)value;}
void sprout_loop_controls(DSP*d,int enabled,int level,int density,int shuffle,int evolution){
    sprout_loop_mix_controls(d,enabled,level,100,density,shuffle,evolution);
}
void sprout_loop_mix_controls(DSP*d,int enabled,int level,int volume,int density,int shuffle,int evolution){
    sprout_loop_playback(d,enabled,level,volume,density,shuffle,evolution,LoopNormal);
}
void sprout_loop_playback(DSP*d,int enabled,int level,int volume,int density,int shuffle,int evolution,int mode){
    if(!d)return;
    if(mode<LoopNormal || mode>LoopGlitch6)mode=LoopNormal;
    // Publish one coherent mix snapshot. Keep both faders at full precision
    // so a quiet setting (e.g. 10% of 1%) still reaches the renderer.
    d->loop->controls=loop_percent(level)|(loop_percent(density)<<7)|
        (loop_percent(shuffle)<<14)|(loop_percent(evolution)<<21)|(enabled?LoopEnabled:0u)|
        ((uint64_t)(volume<0?0:volume>200?200:volume)<<29)|((uint64_t)mode<<37);
}
void sprout_loop_clear(DSP*d){
    if(!d)return;
    atomic_fetch_and(&d->loop->controls,~(uint64_t)LoopEnabled);
    loop_publish(d->loop,&loopEmpty);
}
int sprout_loop_pending(DSP*d){
    if(!d)return 0;
    PhraseLoop*b=d->loop;
    return (b->controls&LoopEnabled) && b->loaded && (b->pending || !b->running);
}
float sprout_loop_phase(DSP*d){
    return d && d->loop->loaded && (d->loop->controls&LoopEnabled)?d->loop->phase:0;
}
int sprout_loop_load(DSP*d,const float*l,const float*r,int n,double rate,int bars){
    return sprout_loop_load_gain(d,l,r,n,rate,bars,1.f);
}
int sprout_loop_load_gain(DSP*d,const float*l,const float*r,int n,double rate,int bars,float playbackGain){
    return sprout_loop_load_timed(d,l,r,n,rate,bars,playbackGain,NULL,NULL,0,0);
}
int sprout_loop_load_timed(DSP*d,const float*l,const float*r,int n,double rate,int bars,float playbackGain,
                           const int*source,const int*target,int count,int joinFrames){
    if(!d || !l || !r || !isfinite(rate) || rate<8000 || rate>384000 ||
       !isfinite(playbackGain) || playbackGain<.05f || playbackGain>PhraseMaxTrim ||
       bars<1 || bars>16 || n<16 || n>12*rate+1)return 0;
    if(count<0 || count>128 || (count && (!source || !target)) || joinFrames<0 || joinFrames>12000)return 0;
    for(int j=0;j<count;j++){
        if(source[j]<0 || source[j]>=n || target[j]<0 || target[j]>=n ||
           abs(target[j]-source[j])>rate*.05 ||
           (j && (source[j]<=source[j-1] || target[j]<=target[j-1])))return 0;
    }
    // Always keep history at the render rate. At e.g. 24 kHz two
    // output frames would overwrite the same entry, shifting the right
    // channel by one sample every time the two heads come back together.
    int memory=(int)fmax(16.,round((double)n*SR/rate));
    LoopTake*t=calloc(1,sizeof(*t)+2*(size_t)(n+memory)*sizeof(float));
    if(!t)return 0;
    t->memory=memory;t->rate=rate/SR;t->frames=n;t->bars=bars;t->joinFrames=joinFrames;
    // 2 ms peak and edge energy. A new attack needs both a local rise
    // and room after the previous syllable. Never sum out opposite channels.
    int bin=(int)round(rate*.002),spacing=(int)round(rate*.042);
    int mark=0;
    float top=0,slow=0,prior=0,al=0,ar=0;
    for(int i=0;i<n;i+=bin){
        float peak=0,edge=0;
        for(int j=i;j<i+bin && j<n;j++){
            if(!isfinite(l[j]) || !isfinite(r[j])){free(t);return 0;}
            // Analyse the original before applying the input correction to
            // the private playback buffer. Never rewrite the dry recording.
            float a=live_clean(l[j]),z=live_clean(r[j]);
            // Extra range is for faint recordings only. Invalid saved
            // gains must never hard-clip a normal-level take.
            if(playbackGain>16.f && fmaxf(fabsf(a),fabsf(z))*playbackGain>.8f){free(t);return 0;}
            t->pcm[j]=live_clean(a*playbackGain);t->pcm[n+j]=live_clean(z*playbackGain);
            peak=fmaxf(peak,fmaxf(fabsf(a),fabsf(z)));
            edge=fmaxf(edge,fmaxf(fabsf(a-al),fabsf(z-ar)));
            al=a;ar=z;
        }
        float power=peak+.75f*edge;
        // A trusted marker wins over a false start in its refractory
        // window, e.g. steady room tone already present on sample zero.
        while(mark<count && source[mark]<i)mark++;
        int marked=mark<count && source[mark]<i+bin;
        int isolated=mark==count || source[mark]>=i+spacing;
        int rise=power>fmaxf(.00002f,.06f*top) && power>1.8f*slow && power>1.35f*prior;
        int spaced=!t->count || i-t->attack[t->count-1]>=spacing;
        if(t->count<LoopMarks && (marked || (isolated && rise && spaced))){
            int at=i;
            if(marked){
                at=source[mark];t->offset[t->count]=target[mark]-at;
            }else{
                while(at+1<i+bin && at+1<n &&
                      fmaxf(fabsf(l[at]),fabsf(r[at]))<.12f*peak)at++;
            }
            t->onset[t->count]=at;
            t->attack[t->count++]=i>bin?i-bin:0;
        }
        if(t->count){
            float*p=t->prominence+t->count-1;
            *p=fmaxf(*p,power);
        }
        top=fmaxf(power,.995f*top);slow+=.095f*(power-slow);prior=power;
    }
    // Touch and seed both history channels off the render thread. On a
    // first pass a read just ahead of the writer can span the raw boundary.
    float*history=t->pcm+2*n;
    if(memory==n)memcpy(history,t->pcm,2*(size_t)n*sizeof(float));
    else {
        double step=(double)n/memory;
        for(int side=0;side<2;side++)for(int i=0;i<memory;i++)
            history[side*memory+i]=warp_sample(t->pcm+side*n,n,i*step,step);
    }
    loop_publish(d->loop,t);
    return 1;
}
static void loop_reset(PhraseLoop*b){
    b->motion=(PhraseMotion){0};
    b->live=b->running=0;b->phase=0;
    b->viewSerial=0;b->viewDirty=1;
    b->joinFrames=0;
    b->bar=b->turn=b->bridge=b->gap=0;b->previous=-1;
    b->output=b->offset=(Pair){0};
    b->overlap=b->enter=0;b->gain=0;
}
// Install a take into a silent looper immediately. A normal import or
// re-enable still waits for A's downbeat. A fresh recording can catch it.
static void loop_join(DSP*d);
static inline void loop_sync(DSP*d){
    PhraseLoop*b=d->loop;
    b->settings=b->controls;
    if(!b->live && b->pending){
        LoopTake*t=atomic_exchange(&b->pending,NULL);
        if(t)loop_install(b,t);
    }
    LoopTake*empty=&loopEmpty;
    if(atomic_compare_exchange_strong(&b->pending,&empty,NULL))loop_install(b,&loopEmpty);
    if(!(b->settings&LoopEnabled) || !b->active){
        if(b->live || b->motion.lastOut.l || b->motion.lastOut.r){
            b->bridge=b->bridgeSize=LoopFade;b->offset=b->motion.lastOut;
            b->motion.lastOut=b->output=(Pair){0};
        }
        if(b->live)b->viewSerial=0;
        b->live=b->running=0;b->phase=0;
    }
    b->target=((b->settings&127)*.01f)*(((b->settings>>29)&255)*.01f);
    if(!((b->settings>>7)&127))b->target=0;
    if(!b->live && b->joinFrames && (b->settings&LoopEnabled))loop_join(d);
}
// For 4+5, use 4/9 of the original take then 5/9, not two equal halves.
// A tempo change doesn't touch the source map or the natural timing inside it.
static void loop_source_bar(PhraseLoop*b,const DSP*d,int steps){
    const LoopTake*t=b->active;
    int before=b->bar*steps,total=t->bars*steps;
    uint64_t plan=d->activePlan;
    if(is_pattern(plan)){
        int count=pattern_count(plan);
        int start=(d->patternIndex+16*count-b->bar)%count;
        before=total=0;
        for(int j=0;j<t->bars;j++){
            int sig=d->meterBook[meter_id(plan,(start+j)%count)];
            int length=sig_beats(sig)*sig_unit(sig);
            if(j<b->bar)before+=length;
            total+=length;
        }
    }
    b->first=(int)llround((double)t->frames*before/total);
    b->last=(int)llround((double)t->frames*(before+steps)/total);
    // Very short synthetic clips can have less than one sample per beat.
    if(b->first>=t->frames)b->first=t->frames-1;
    if(b->last<=b->first)b->last=b->first+1;
    int minGap=(int)(.027*SR*t->rate);
    int pre=(int)lround(.002*SR*t->rate);
    b->grid[0]=b->edge[0]=b->first;b->cells=1;b->accent[0]=0;b->lead[0]=0;
    float peak=0;
    for(int j=0;j<t->count;j++){
        int onset=t->onset[j],shift=t->offset[j];
        if(onset<b->first || onset>=b->last)continue;
        if(onset+shift<b->first || onset+shift>=b->last)shift=0;
        // The incoming attack must land at onset + shift even if its
        // pre-roll would have to begin before the first sample of a bar.
        int at=onset-pre;
        if(at<b->first)at=b->first;
        if(at+shift<b->first)at=b->first-shift;
        int gap=at-b->edge[b->cells-1];
        if((gap>minGap || (gap>0 && shift && b->cells==1)) && b->last-at>minGap && b->cells<LoopCells){
            int previous=b->grid[b->cells-1];
            int target=at+shift;
            if(target<previous || target>=b->last)target=at;
            if(target>=previous){
                b->edge[b->cells]=at;b->grid[b->cells]=target;b->accent[b->cells++]=0;
            }
        }
        int cell=b->cells-1;
        float*value=&b->accent[cell];
        if(!*value)b->lead[cell]=onset-b->edge[cell];
        *value=fmaxf(*value,t->prominence[j]);peak=fmaxf(peak,*value);
    }
    // Do not manufacture syllables from a sustained sound. Density can
    // leave beat-length rests in one, without shuffling or retriggering it.
    if(b->cells==1 && ((b->settings>>7)&127)<100){
        int cells=(int)fmin(steps/4,(b->last-b->first)/(.24*SR*t->rate));
        b->cells=cells>LoopCells?LoopCells:cells>1?cells:1;
        for(int j=0;j<b->cells;j++){
            b->grid[j]=b->edge[j]=b->first+(b->last-b->first)*j/b->cells;
            b->accent[j]=0;b->lead[j]=0;
        }
    }else if(peak>0){
        for(int j=0;j<b->cells;j++)b->accent[j]/=peak;
    }
    b->grid[b->cells]=b->edge[b->cells]=b->last;b->lead[b->cells]=0;b->strongest=0;
    for(int j=0;j<b->cells;j++){
        // Distinguish a real rest from a cut in a ringing note. Compare
        // the last 6 ms in both channels, including opposite-polarity tails.
        int end=b->edge[j+1],span=end-b->edge[j];
        if(span>3*pre)span=3*pre;
        float energy=0;
        for(int k=0;k<24;k++){
            int i=end-1-k*span/24;
            float x=t->pcm[i],y=t->pcm[t->frames+i];
            energy+=x*x+y*y;
        }
        b->ring[j]=energy>.000096f;
    }
    for(int j=1;j<b->cells;j++)if(b->accent[j]>b->accent[b->strongest])b->strongest=j;
}
static inline int loop_at(const PhraseLoop*b,int cell){
    return (int)llround((double)(b->grid[cell]-b->first)*b->span/(b->last-b->first));
}
// Make room for a small timing correction inside a ringing tail rather
// than inserting digital silence. Both readers run at the recorded pitch.
// Read only the sustain of this note, never its attack or the next note.
static void loop_extend(LoopVoice*v,const LoopTake*t,int extra,int natural){
    if(extra<=2 || extra>1200 || natural<=extra+1488 || v->age+480>=natural)return;
    int back=extra,search=natural-extra-1440;
    if(search>384)search=384;
    const float*l=t->pcm+v->start,*r=l+t->frames;
    float best=-1;int pick=back;
    for(int lag=back;lag<=back+search;lag+=2){
        float power=.000000001f,dot=0;
        for(int k=1;k<=16;k++){
            int i=(int)((natural-18*k)*t->rate),j=(int)((natural-18*k-lag)*t->rate);
            power+=l[i]*l[i]+r[i]*r[i]+l[j]*l[j]+r[j]*r[j];
            dot+=l[i]*l[j]+r[i]*r[j];
        }
        float score=2*dot/power;
        if(score>best){best=score;pick=lag;}
        if(score>.985f)break;
    }
    if(best<.40f)return;
    v->back=pick;v->blend=natural-288;
}
static void loop_limit(PhraseLoop*b,int end){
    LoopVoice*v=&b->voice;
    int natural=(int)ceil(v->length/b->active->rate);
    int available=v->age+(end-b->pulse);
    v->release=0;
    if(v->sound && !v->back && b->cells>1 && b->ring[v->cell] && b->accent[v->cell]>0)
        loop_extend(v,b->active,available-natural,natural);
    natural+=v->back;
    v->play=natural<available?natural:available;
    if(natural+2<available || (natural>available+2 && !b->ring[v->cell])){
        int fade=(v->play-v->age)/4;
        v->release=fade<240?fade:240;
    }
    b->next=end;
}
// A short isolated hit may answer another short hit. Never substitute a
// fragment much shorter than a connected note, then wait in silence.
static int loop_fit(const PhraseLoop*b,int cell,int source){
    if(source==cell || !b->ring[cell])return source;
    double rate=b->active->rate;
    double need=(loop_at(b,cell+1)-loop_at(b,cell))*rate;
    if(need<=0)return cell;
    double best=1e20;
    int pick=cell;
    for(int k=0;k<b->cells;k++){
        int j=(source+k)%b->cells;
        if(b->accent[j]<.06f*b->accent[cell])continue;
        double have=b->edge[j+1]-b->edge[j]+b->lead[cell]-b->lead[j];
        if(have<need-1200*rate || (have<need+2*rate && !b->ring[j]))continue;
        double score=fabs(have-need)/need+(have<need-2*rate?.35:0);
        if(!k && score<.50)return j;
        if(score<best && j!=cell){pick=j;best=score;}
    }
    return pick;
}
// Keep each onset's original destination. Density favours strong attacks;
// shuffle borrows another syllable, while evolution develops a four-bar
// call/answer: statement, nearby answer, longer quote, then a return.
static void loop_launch(PhraseLoop*b,int cell,int elapsed){
    unsigned seed=b->seed+cell*65729u;
    int count=b->cells;
    float density=((b->settings>>7)&127)*.01f,shuffle=((b->settings>>14)&127)*.01f;
    float evo=((b->settings>>21)&127)*.01f;
    int source=cell;
    int home=cell==b->strongest;
    float rank=home?0.f:(.09f+.88f*(float)rnd(seed,731))*(1.1f-.32f*b->accent[cell]);
    int sound=density>=1 || density>rank;
    int vary=sound && !home && b->accent[cell]>0;
    if(vary && rnd(seed,732)<shuffle){
        int reach=1+(int)((count-2)*shuffle);
        int offset=1+(int)(rnd(seed,733)*reach);
        source=(cell+count+(rnd(seed,734)<.5?-offset:offset))%count;
        // Keep rests as rests rather than replacing a voiced syllable
        // with a silent pickup.
        if(b->accent[source]<.06f*b->accent[cell])source=b->strongest;
    }
    unsigned turn=b->turn%4;
    float progress=(cell+1.f)/count;
    int closing=cell+1==count;
    float chance=evo*(.12f+.22f*turn+.36f*progress);
    if(turn && vary &&
       (rnd(seed,736+turn)<chance || (closing && evo>.55f))){
        if(turn==1)source=cell?cell-1:source;
        else if(turn==2)source=cell>1?cell-2:b->strongest;
        else source=closing?b->strongest:(count-cell)%count;
        if(b->accent[source]<.06f*b->accent[cell])source=cell;
    }
    source=loop_fit(b,cell,source);
    int delta=b->lead[source]-b->lead[cell];
    int start=b->edge[source]+(delta>0?delta:0);
    int len=b->edge[source+1]-start;
    int delay=delta<0?(int)lround(-delta/b->active->rate):0;
    LoopVoice old=b->voice;
    b->viewDirty=1;
    b->voice=(LoopVoice){.cell=cell,.start=start,.length=len,.age=elapsed-delay,
        .sound=sound,.handle=b->lead[source+1],.delay=delay,.pickup=b->edge[cell]};
    loop_limit(b,loop_at(b,cell+1));
    // If the two readers meet, use the PCM straight through. Otherwise
    // cross only the pre-onset handles, not the attack itself.
    b->overlap=b->enter=0;
    int joined=b->previous==start && sound && !elapsed && !delay && !old.back &&
        fabs(old.age*b->active->rate-old.length)<1.001;
    if(joined)return;
    int width=(int)floor(b->lead[cell]/b->active->rate);
    if(!sound)width=LoopFade;
    if(width>LoopFade)width=LoopFade;
    if(old.back && old.age<=old.blend)old.back=0;
    if(b->previous>0 && old.sound && old.age>=0 && !old.release){
        int room=(int)floor((old.length+old.handle)/b->active->rate)-old.age+old.back;
        if(room<width)width=room;
        if(width>4){
            b->outgoing=old;b->overlap=b->overlapSize=width;
            b->bridge=0;b->gap=0;return;
        }
    }
    b->previous=-1;
    b->enter=(int)fmin(LoopFade,floor(b->lead[cell]/b->active->rate));
}
// Start, replacement, meter and tempo all use A's actual fractional step
// clock. There is no autonomous timer to drift against a long performance.
static void loop_begin(DSP*d,int steps){
    PhraseLoop*b=d->loop;
    b->joinFrames=0;
    if(!b->live){
        b->motion=(PhraseMotion){0};
        b->bar=0;b->turn=0;b->gain=b->target;b->previous=-1;b->gap=0;
        b->overlap=b->enter=0;
    }else{
        b->bar=(b->bar+1)%b->active->bars;
        if(!b->bar){
            b->motion.lap++;
            if(!d->v[6])b->motion.needPlan=1;
        }
        if(!d->v[6])b->turn++;
    }
    unsigned seed=(unsigned)d->performance;
    if(d->v[6])b->turn=seed%4+b->bar;
    b->seed=seed+b->bar*22571u;
    b->live=b->running=1;
    loop_source_bar(b,d,steps);
}
// A human pressing stop on the audible one is already behind the queued
// audio. Join the current bar using the actual render cursor, without
// restarting either deck or playing the rest of the loop late.
static void loop_join(DSP*d){
    PhraseLoop*b=d->loop;
    int maxLag=b->joinFrames,steps=d->v[31],index=d->v[9];
    b->joinFrames=0;
    if(!b->active || steps<=0 || index<0 || d->stepFrames<=0)return;
    int step=index%steps;
    double passed=(step+1)*d->stepFrames-d->frames;
    double remaining=d->frames+(steps-step-1)*d->stepFrames;
    if(passed<0 || passed>maxLag || remaining<=0 || passed*2>=remaining)return;
    loop_begin(d,steps);
    b->step=d->stepFrames;b->pulse=(int)llround(passed);
    b->span=b->pulse+(int)ceil(remaining);
    int cell=0;
    while(cell+1<b->cells && loop_at(b,cell+1)<=b->pulse)cell++;
    // Keep the downbeat attack, even if the UI stopped the recorder a
    // few buffers late. A leading rest, however, must elapse in time.
    int age=b->accent[cell]>0 ? 0:b->pulse-loop_at(b,cell);
    loop_launch(b,cell,age);
}
static void loop_tick(DSP*d,int step,int steps){
    PhraseLoop*b=d->loop;
    if(!step){
        LoopTake*t=atomic_exchange(&b->pending,NULL);
        if(t)loop_install(b,t);
        if(!(b->settings&LoopEnabled) || !b->active)return;
        loop_begin(d,steps);
    }
    if(!b->live || (step && b->step==d->stepFrames))return;
    b->viewDirty=1;
    b->step=d->stepFrames;
    int remaining=(int)ceil(d->frames+(steps-step-1)*b->step);
    b->pulse=(int)lround(step*b->step);
    b->span=b->pulse+(remaining>0?remaining:1);b->next=b->pulse;
    if(step){
        // A tempo move during a syllable shifts the next trigger, not
        // the read head of the current voice. Never revive a finished one.
        LoopVoice*v=&b->voice;
        int end=loop_at(b,v->cell+1);
        if(end>b->pulse){
            if(v->age<v->play-v->release)loop_limit(b,end);
            else b->next=end;
        }
    }
}
static inline void loop_stamp(PhraseLoop*b,int64_t frame,int audible){
    const LoopVoice*v=&b->voice;
    int state=!audible ? 0:v->age<0 ? 1:v->back && v->age>=v->blend+144 ? 3:2;
    int dual=b->motion.mode>0;
    if(dual && audible)state=4;
    if(!b->viewDirty && state==b->viewState && (frame&(dual?127:1023)))return;
    b->viewState=state;b->viewDirty=0;
    const LoopTake*t=b->active;
    int start=state==1?v->pickup:v->start;
    int end=state==1?b->edge[v->cell+1]:start+v->length;
    int age=v->age+(state==1?v->delay:state==3?-v->back:0);
    double pos=start+age*t->rate;
    double step=(double)(b->last-b->first)/b->span;
    uint64_t id=b->viewSerial+1;
    LoopView*s=&b->views[id%LoopViews];
    s->serial=0;
    s->frame=frame;s->active=state!=0;
    s->start=start/(float)t->frames;s->end=end/(float)t->frames;
    s->position=(float)(pos/t->frames);s->readStep=(float)(t->rate/t->frames);
    s->phase=(float)((b->first+b->pulse*step)/t->frames);
    s->clockStep=(float)(step/t->frames);
    s->dual=dual;s->second=b->motion.second;
    if(dual){
        s->start=b->motion.lo;s->end=b->motion.hi;
        s->position=b->motion.pos;s->readStep=0;
    }
    s->serial=id;b->viewSerial=id;
}
int sprout_loop_cursor(DSP*d,int64_t frame,SproutLoopCursor*out){
    if(!d || !out || frame< -1)return 0;
    const PhraseLoop*b=d->loop;
    if(!b->running || !b->loaded || !(b->controls&LoopEnabled) || b->pending)return 0;
    int64_t latest=b->latest;
    if(frame<0 || frame>latest)frame=latest;
    uint64_t newest=b->viewSerial;
    for(uint64_t id=newest;id && newest-id<LoopViews;id--){
        const LoopView*s=&b->views[id%LoopViews];
        if(s->serial!=id)break;
        int64_t first=s->frame;
        if(first>frame)continue;
        float dt=(float)(frame-first);
        SproutLoopCursor c={.active=s->active,.start=s->start,.end=s->end,.dual=s->dual,.second=s->second};
        c.phase=fminf(1.f,s->phase+dt*s->clockStep);
        c.position=c.active ? fmaxf(c.start,fminf(c.end,s->position+dt*s->readStep)):c.phase;
        if(s->serial!=id || b->viewSerial<id)break;
        *out=c;
        return 1;
    }
    return 0;
}
static inline Pair loop_render(PhraseLoop*b,int64_t frame,int hidden){
    Pair out={0};
    if(b->live){
        if(b->pulse>=b->next && b->pulse<b->span){
            int cell=0;
            while(cell+1<b->cells && loop_at(b,cell+1)<=b->pulse)cell++;
            loop_launch(b,cell,b->pulse-loop_at(b,cell));
        }
        LoopVoice*v=&b->voice;
        int audible=v->sound && v->age<v->play;
        int visible=audible;
        const LoopTake*t=b->active;
        double rate=t->rate;
        if(audible && v->age<0){
            // A donor starting at sample zero has no pre-roll to borrow.
            // Keep the destination's own lead-in up to the actual attack.
            const float*l=t->pcm+v->pickup,*r=l+t->frames;
            warp_mix(l,r,t->frames-v->pickup,(v->age+v->delay)*rate,rate,0,1,&out.l,&out.r);
        }else if(audible){
            const float*l=t->pcm+v->start,*r=l+t->frames;
            float envelope=1;
            if(v->play-v->age<v->release){
                float u=(v->play-v->age)/(float)v->release;
                envelope=u*u*(3-2*u);
            }
            float splice=0;
            if(v->back && v->age>v->blend){
                float x=fminf(1,(v->age-v->blend)/288.f);
                splice=x*x*(3-2*x);
                warp_mix(l,r,v->length,(v->age-v->back)*rate,rate,0,envelope*splice,&out.l,&out.r);
            }
            if(splice<1)warp_mix(l,r,v->length,v->age*rate,rate,0,envelope*(1-splice),&out.l,&out.r);
        }
        int crossing=b->overlap>0;
        if(crossing){
            LoopVoice*prev=&b->outgoing;
            const float*l=t->pcm+prev->start,*r=l+t->frames;
            float u=(float)b->overlap--/b->overlapSize,g=u*u*(3-2*u);
            out.l*=1-g;out.r*=1-g;
            warp_mix(l,r,prev->length+prev->handle,(prev->age++-prev->back)*rate,rate,0,g,&out.l,&out.r);
        }
        Pair dry=out;
        b->gain+=.008f*(b->target-b->gain);
        // At up to 2x, Float rounding can stall the ramp 7.5e-6 short.
        if(fabsf(b->gain-b->target)<.00001f)b->gain=b->target;
        out.l*=b->gain;out.r*=b->gain;
        // A sub-sample rounding difference between the two clocks must
        // not notch a continuous sound. A real rest stays silent.
        if(v->sound && v->age>=0 && !audible && !v->release && v->age-v->play<2){
            out=b->output;audible=1;
        }
        int instant=audible && !v->age && !b->lead[v->cell] && b->accent[v->cell]>0;
        if(instant)b->bridge=0;
        if(!crossing && !instant && ((b->previous<0 && (b->output.l || b->output.r)) || (b->gap && audible))){
            b->offset=b->output;b->bridge=b->bridgeSize=b->enter>0?b->enter:LoopFade;
        }
        b->gap=!audible;
        b->previous=audible?v->start+v->length:0;
        if(b->bridge){
            float u=(float)b->bridge--/b->bridgeSize,z=u*u*(3-2*u);
            out.l+=(b->offset.l-out.l)*z;out.r+=(b->offset.r-out.r)*z;
        }
        b->output=out;
        out=phrase_effect(b,dry,out);
        loop_stamp(b,frame,(visible || b->motion.mode) && !hidden && ((b->settings>>7)&127));
        v->age++;b->pulse++;
    }else if(b->bridge){
        float u=b->bridge--*(1.f/LoopFade),z=u*u*(3-2*u);
        out=(Pair){b->offset.l*z,b->offset.r*z};
    }
    return out;
}
static inline void loop_progress(PhraseLoop*b,int64_t frame){
    if(b->live){
        b->latest=frame;
        float within=fminf(1.f,b->pulse/(float)b->span);
        b->phase=(b->first+(b->last-b->first)*within)/b->active->frames;
    }
}
