#pragma once
// Prepared off-thread. Publish only immutable clips and retire a replaced
// phrase on the UI thread. Never reopen the device to change accompaniment.
typedef struct {float*pcm;int n;double rate;float gain;int borrowed;float peak;} DuoClip;
// Parts 0,1,2 are A drum, continuous recording, B drum respectively.
// The pair weights apply only when both decks are routed into U.
typedef struct {double phase,played;DuoClip part[3];float pairA,pairB;int timed;} DuoHit;
typedef struct {int offset,index,drums;} DuoCue;
enum { DuoColors=6 };
typedef struct {DuoClip sound;float color,force;} DuoStroke;
typedef struct {int n;DuoStroke note[DuoColors];} DuoKit;
struct Unison {int count,bars,routes;DuoKit kit[2];DuoHit events[CookMax];struct Unison*next;};
// A sustained recording must not be evicted by a run of 24 drum notes.
enum { DuoDrums=48, DuoAnswers=12, DuoVocal=DuoDrums+DuoAnswers, DuoCount=DuoVocal+1 };
typedef struct {
    const DuoClip *next;
    int offset,lane,used,run,priorLane,started;
    unsigned head,turn;
    double since,before,prior,after;
    float level,touch,velocity;
} DuoAnswer;
typedef struct {const DuoClip*clip;int age,duration;double speed;float gain;int fade;} DuoReader;
// Render both decks continuously. Fade their contribution to the mix
// without changing any fader, voice, pattern, or recording state.
typedef struct {
    Pair last[3];
    float gain,target,delta,edge;
    int ramp,tail;
} DuoBed;
typedef struct {
    _Atomic(Unison*) pending,retired;
    DuoBed bed;
    DuoAnswer answer;
    Unison *active;
    // Low two bits encode the mode + 1. The serial advances only on
    // an off -> on edge, so rapid re-presses survive an audio callback.
    _Atomic unsigned command;
    _Atomic int hits,follow;
    // Cues for one sixteenth, sorted by their actual frame. Each cue is
    // armed at most once per loop, even during a live sweep of the dial.
    DuoCue queue[CookMax];
    unsigned char armed[CookMax];
    int read,count,elapsed,limitFrom,limitAt;
    float pitchA;
    unsigned observed;
    int route;float pitchB;
    int mode,localBar,position,lap;
    DuoReader voices[DuoCount];
    unsigned head;
    int tail,selected,first,scoreStep;
    float coincidence,cross,energy;
    float l,r,oldL,oldR,level;
} DuoBus;
Unison* sprout_unison_new(int bars){
    if(bars<1||bars>64)return NULL;
    Unison*u=calloc(1,sizeof *u);if(u)u->bars=bars;return u;
}
void sprout_unison_free(Unison*u){
    while(u){
        Unison*next=u->next;
        for(int i=0;i<u->count;i++)for(int k=0;k<3;k++){
            DuoClip*c=&u->events[i].part[k];if(!c->borrowed)free(c->pcm);
        }
        for(int k=0;k<2;k++)for(int j=0;j<u->kit[k].n;j++)free(u->kit[k].note[j].sound.pcm);
        free(u);u=next;
    }
}
int sprout_unison_event(Unison*u,double phase){
    if(!u||u->count>=CookMax||!isfinite(phase)||phase<0||phase>=1)return 0;
    u->events[u->count++].phase=phase;return 1;
}
int sprout_unison_timing(Unison*u,double played){
    if(!u || !u->count || !isfinite(played) || played<0 || played>=1)return 0;
    DuoHit*h=&u->events[u->count-1];
    h->timed=1;h->played=played;return 1;
}
static int duo_copy(DuoClip*c,const float*l,const float*r,int n,double rate,float gain){
    if(!l||!r||n<16||!isfinite(rate)||rate<8000||rate>384000||n>rate*12+1||
       !isfinite(gain)||gain<0||gain>20||c->pcm)return 0;
    float*buf=malloc(sizeof(float)*2*n);if(!buf)return 0;
    float peak=0;
    for(int i=0;i<n;i++){
        buf[i]=live_clean(l[i]);buf[i+n]=live_clean(r[i]);
        peak=fmaxf(peak,fmaxf(fabsf(buf[i]),fabsf(buf[i+n])));
    }
    *c=(DuoClip){buf,n,rate/SR,gain,0,peak};return 1;
}
int sprout_unison_color(Unison*u,int lane,const float*l,const float*r,int n,double rate,float color,float force){
    if(!u || lane<0 || lane>1 || !isfinite(color) || color<0 || color>1 ||
       !isfinite(force) || force<0 || force>1 || n>245760 || n>rate*1.65)return 0;
    DuoKit*k=u->kit+lane;
    if(k->n>=DuoColors)return 0;
    DuoStroke*s=k->note+k->n;
    if(!duo_copy(&s->sound,l,r,n,rate,1))return 0;
    s->color=color;s->force=force;k->n++;
    return 1;
}
static int duo_part(Unison*u,int voice,const float*l,const float*r,int n,double rate,float gain){
    if(!u || !u->count || voice<0 || voice>2)return 0;
    return duo_copy(&u->events[u->count-1].part[voice],l,r,n,rate,gain);
}
int sprout_unison_part(Unison*u,int voice,const float*l,const float*r,int n,double rate,float gain){
    return voice<=1 && duo_part(u,voice,l,r,n,rate,gain);
}
int sprout_unison_backing(Unison*u,const float*l,const float*r,int n,double rate,float gain,float a,float b){
    if(!isfinite(a)||!isfinite(b)||a<0||b<0||a>1||b>1||a*a+b*b>1.001f)return 0;
    if(!duo_part(u,2,l,r,n,rate,gain))return 0;
    DuoHit*h=&u->events[u->count-1];
    h->pairA=a;h->pairB=b;return 1;
}
// At 32 ms spacing a 12-second take can have 375 onsets. Repeating
// the same drum must not duplicate seconds of PCM on every note.
int sprout_unison_reuse(Unison*u,int part,int source,float gain,float a,float b){
    if(!u || (part!=0 && part!=2) || source<0 || source>=u->count-1 ||
       !isfinite(gain) || gain<0 || gain>20 || !isfinite(a) || !isfinite(b) ||
       a<0 || b<0 || a>1 || b>1 || a*a+b*b>1.001f)return 0;
    DuoClip*base=&u->events[source].part[part];
    DuoHit*h=&u->events[u->count-1];
    if(!base->pcm || h->part[part].pcm)return 0;
    h->part[part]=*base;h->part[part].borrowed=1;h->part[part].gain=gain;
    if(part==2){h->pairA=a;h->pairB=b;}
    return 1;
}
static inline float duo_weight(const DuoHit*h,int route,int part){
    if(!h->part[2].pcm)return part==0?1.f:0.f;
    if(route==RouteBoth)return part==2?h->pairB:h->pairA;
    return (route==RouteB)==(part==2)?1.f:0.f;
}
static inline float duo_force(const DuoHit*h,int route){
    return fmaxf(h->part[0].peak*h->part[0].gain*duo_weight(h,route,0),
                 h->part[2].peak*h->part[2].gain*duo_weight(h,route,2));
}
// Publish the set of usable kits off the audio thread. An empty or
// voice-only take must not silence the playing drum tracks.
static void duo_kits(Unison*u){
    for(int route=RouteA;route<=RouteBoth;route++){
        for(int j=0;j<u->count;j++)if(duo_force(&u->events[j],route)>0){
            u->routes|=1<<route;
            break;
        }
    }
}
// A and A+B share A’s bar. Only a change of conductor requires a new entrance.
static void duo_route(DuoBus*b,int route,int pitchB){
    if(route!=b->route){
        if((route==RouteB)!=(b->route==RouteB))b->scoreStep=-1;
        if(b->route)memset(b->voices,0,DuoVocal*sizeof(DuoReader));
        b->answer=(DuoAnswer){0};
        b->route=route;
    }
    b->pitchB=pitchB ? exp2f(fminf(120.f,fmaxf(-120.f,pitchB))/120.f):1.f;
}
static void duo_reset(DuoBus*b){
    memset(b->voices,0,sizeof b->voices);
    b->head=b->tail=b->hits=b->selected=0;b->first=1;
    b->answer=(DuoAnswer){0};
    b->bed=(DuoBed){.gain=1,.target=1};
    b->count=b->read=b->elapsed=0;
    b->observed=b->localBar=b->position=b->lap=0;
    b->coincidence=b->cross=b->energy=0;b->route=0;b->mode=b->scoreStep=-1;
    b->l=b->r=b->oldL=b->oldR=b->level=0;
}
static void duo_dispose(DuoBus*b){
    sprout_unison_free(b->active);sprout_unison_free(b->pending);sprout_unison_free(b->retired);
}
static inline int duo_control(DuoBus*b){
    unsigned command=b->command;
    b->mode=(int)(command&3u)-1;
    // Negative score with an enabled mode is a cancellable arm, retained
    // across callbacks until the selected lane presents a real bar edge.
    if(b->mode<0 || (command>>2)!=(b->observed>>2)){
        b->scoreStep=-1;b->read=b->count=0;
    }
    b->observed=command;
    return b->mode;
}
// Keep non-zero attacks off the one when a shorter meter rounds a
// pickup down to zero or the last hit up through the end of the loop.
// Match the grid in RhythmScore.swift.
static inline int duo_slot(double phase,int steps){
    if(phase==0 || steps<=1)return 0;
    int i=(int)llround(phase*steps);
    return i<1?1:i>=steps?steps-1:i;
}
static inline void duo_limit(DuoBus*b,int from,int window){
    for(int j=from;j<DuoCount;j++){
        DuoReader*v=&b->voices[j];
        if(!v->clip || v->duration-v->age<=window)continue;
        v->duration=v->age+window;
        v->fade=window<576?window:576;
    }
}
static inline void duo_trigger(DuoBus*b,DuoCue cue,int mode){
    const DuoHit*h=&b->active->events[cue.index];
    for(int k=0;k<3;k++){
        const DuoClip*c=&h->part[k];
        int vocal=k==1;
        if((!vocal && !cue.drums) || !c->pcm || (mode!=2 && mode!=vocal))continue;
        float weight=vocal?(mode==2?.79f:1.f):duo_weight(h,b->route,k);
        if(weight<=0)continue;
        double speed=c->rate*(vocal?1.f:k==2?b->pitchB:b->pitchA);
        int length=(int)((c->n-1)/speed);
        if(length<4)continue;
        DuoReader*v=&b->voices[vocal?DuoVocal:b->head++%DuoDrums];
        *v=(DuoReader){c,0,length,speed,c->gain*weight,192};
    }
    if(cue.drums)b->hits++;
}
// Called on the common sample clock, after both lanes have committed
// any pending meter change. A pickup is part of the score, not a cue
// to advance its clock. Never seek either deck or restart its FX.
static void duo_launch(DuoBus*b,int phase,int bar,double step,float pitch,int bypass,double span){
    b->answer.next=NULL;
    if(phase==0){
        Unison*u=atomic_exchange(&b->pending,NULL);
        if(u){
            memset(b->voices,0,sizeof b->voices);
            if(b->active){
                Unison*old=b->active;old->next=atomic_load(&b->retired);
                while(!atomic_compare_exchange_strong(&b->retired,&old->next,old)){}
            }
            b->active=u;b->hits=0;b->scoreStep=-1;
        }
    }
    const Unison*u=b->active;
    if(!u || !u->count || bar<1 || b->mode<0 || bypass){
        b->scoreStep=-1;b->count=b->read=0;return;
    }
    if(b->scoreStep<0){
        if(phase!=0)return;
        if(b->selected && !b->first){b->oldL=b->l;b->oldR=b->r;b->tail=192;}
        memset(b->voices,0,sizeof b->voices);
        b->answer=(DuoAnswer){.since=100};
        b->head=0;b->lap=0;b->energy=b->cross=b->coincidence=0;
    }else if(!phase){
        b->lap=(b->lap+1)%u->bars;
    }
    b->position=phase;b->localBar=bar;
    int steps=u->bars*b->localBar;
    // U always enters at score step zero, including any written rest.
    int at=b->lap*b->localBar+b->position;
    b->scoreStep=at;
    b->count=b->read=b->elapsed=0;b->pitchA=pitch;
    if(!at)memset(b->armed,0,sizeof b->armed);
    // Never move or thin performed notes when adding responses.
    // Bracket this tick with actual score onsets, including the pickup.
    DuoAnswer *a=&b->answer;
    a->before=a->prior=-1;a->after=steps-at;a->touch=.75f;a->velocity=1.f;
    // The transport carries its fractional-frame residual between ticks.
    double width=step,residual=span-step;
    int window=(int)ceil(span);
    int landing=0,voiceNext=0;
    for(int j=0;j<u->count;j++){
        const DuoHit*h=&u->events[j];
        double grid=duo_slot(h->phase,steps);
        double pos=h->timed ? h->played*steps:grid;
        // Normalizing over several unequal bars can leave an exact
        // beat one ULP below its tick. Assign it to the intended tick.
        if(fabs(pos-round(pos))<1e-8)pos=round(pos);
        if(pos>=steps)pos=nextafter((double)steps,0.);
        int drum=1;
        double delta=pos-at;
        if(delta<=0 && (a->before<0 || -delta<a->before)){
            a->prior=a->before;a->before=-delta;a->touch=duo_force(h,b->route);
            // Both kits share the performer's touch before lane balancing.
            // The suggested answer must not depend on a donor's peak level.
            a->velocity=fminf(1.f,fmaxf(h->part[0].gain,h->part[2].gain));
        }else if(delta<=0 && -delta>a->before && (a->prior<0 || -delta<a->prior)){
            a->prior=-delta;
        }
        if(delta>0 && delta<a->after)a->after=delta;
        if(pos<1e-8 && (drum || h->part[1].pcm))landing=1;
        // A performed downbeat can sit just behind the line. Keep the
        // outgoing drum's decay underneath it without shifting any cue.
        // Use the measured offset, not a rounded slot alone. The vocal
        // reader still ends at the loop edge, as do drums before a rest.
        if(!landing && at+1==steps && !grid && h->timed && drum &&
           h->played*steps*step<SR/50+.5 && duo_force(h,b->route)>0)landing=1;
        if(b->armed[j])continue;
        if(pos>=at+1){
            if(pos<at+2 && h->part[1].pcm){
                int ahead=window+(int)lround((pos-(at+1))*step);
                if(!voiceNext || ahead<voiceNext)voiceNext=ahead;
            }
            continue;
        }
        b->armed[j]=1;
        if(bypass || (!drum && !h->part[1].pcm))continue;
        int offset=(int)lround((pos-at)*width+residual);
        if(offset>=window)offset=window-1;
        if(offset<0)offset=0;
        int i=b->count++;
        while(i>0 && b->queue[i-1].offset>offset){
            b->queue[i]=b->queue[i-1];i--;
        }
        b->queue[i]=(DuoCue){offset,j,drum};
    }
    // Coalesce only coincident drum starts. Distinct strikes in the
    // same sixteenth (including real triplets) keep their own times.
    // Keep the recording cue even when its drum loses a collision.
    {
        int prior=-1;
        for(int j=0;j<b->count;j++){
            DuoCue*q=b->queue+j;
            if(!q->drums)continue;
            if(prior>=0 && q->offset==b->queue[prior].offset){
                DuoCue*old=b->queue+prior;
                if(duo_force(u->events+old->index,b->route)>=duo_force(u->events+q->index,b->route)){
                    q->drums=0;continue;
                }
                old->drums=0;
            }
            prior=j;
        }
    }
    // Let a connected vocal ring across all drum cues. Only a new
    // phrase or loop boundary may release it. An opening rest is silent.
    b->limitAt=at+1==steps?window:voiceNext;
    b->limitFrom=at+1==steps && !landing?0:DuoVocal;
    if(b->limitAt)duo_limit(b,b->limitFrom,b->limitAt);
    for(int i=0;i<b->count;i++){
        DuoCue q=b->queue[i];
        if(u->events[q.index].part[1].pcm){
            if(q.offset)duo_limit(b,DuoVocal,q.offset);
            break;
        }
    }
}
// At full follow U owns the rhythm, including the rests. The selected
// route chooses the kit, not a second rhythm on the opposite deck. Solo
// monitoring continues to use the untouched overlay outside this mix.
static inline int duo_has_kit(const DuoBus*b,int mode,float mix,float drum){
    return b->scoreStep>=0 && (mode==0 || mode==2) && mix>0 && drum>0 &&
           b->active && (b->active->routes&(1<<b->route));
}
static inline float duo_background(DuoBus*b,Pair*src,Pair*common,float voice,float overlay,float side,
                                   int mode,int bypass,float mix,float drum){
    DuoBed*w=&b->bed;
    float target=1;
    // The lanes supply rhythm and timbres, not a second copy of the beat.
    if(!bypass && duo_has_kit(b,mode,mix,drum))target=0;
    if(b->first || bypass){
        w->gain=w->target=target;w->tail=w->ramp=0;
    }else if(target!=w->target){
        if(!b->selected && target<w->gain){
            // New bar. Fade only the very last pre-launch sample. Fading
            // the live drums here would let a new downbeat into a rest.
            w->edge=w->gain-target;w->tail=96;w->ramp=0;w->gain=target;
        }else{
            w->ramp=192;w->delta=(target-w->gain)/w->ramp;
        }
        w->target=target;
    }
    if(w->ramp){
        if(--w->ramp)w->gain+=w->delta;
        else w->gain=w->target;
    }
    Pair layer={overlay+side,overlay-side};
    if(w->gain!=1 || w->tail){
        float x=w->tail?w->tail--/96.f:0;
        float out=x*x*(3.f-2.f*x)*w->edge;
        for(int k=0;k<3;k++){
            Pair*lane=k?src+k:&layer;
            lane->l=lane->l*w->gain+w->last[k].l*out;
            lane->r=lane->r*w->gain+w->last[k].r*out;
        }
        *common=(Pair){voice+layer.l,voice+layer.r};
    }
    if(!w->tail){
        w->last[0]=layer;w->last[1]=src[RouteA];w->last[2]=src[RouteB];
    }
    return w->gain;
}
// Estimate signed coherence of the two drum signals (roughly 2 ms).
// Duplicated attacks need less reinforcement. Opposite-polarity copies
// must not hollow out the downbeat. Never duck the dry groove or voice.
static inline float duo_support(DuoBus*b,Pair dry,float x,float y){
    float power=dry.l*dry.l+dry.r*dry.r+x*x+y*y;
    b->energy+=.012f*(power-b->energy);
    b->cross+=.012f*(2*(dry.l*x+dry.r*y)-b->cross);
    if(b->energy<1e-14f)b->energy=b->cross=0;
    float c=b->cross/(b->energy+.000005f);
    float amount=fminf(1.f,fmaxf(0,(fabsf(c)-.56f)*2.5f));
    float target=(c<0 ? .97f:.44f)*amount*amount*(3-2*amount);
    b->coincidence+=(target-b->coincidence)*(target>b->coincidence?.095f:.012f);
    if(b->coincidence<.000001f)b->coincidence=0;
    return 1-b->coincidence;
}
// Render only the added part. Rests, zero gain and an unarmed U contribute
// exactly zero to either deck, including during the first and last ramp.
static inline Pair duo_render(DuoBus*b,Pair dry,float mix,int mode,int bypass,float voice,float drum){
    int selected=b->scoreStep>=0 && mode>=0 && !bypass;
    if(b->first || bypass){
        b->first=0;b->selected=selected;b->tail=0;b->level=mix;
        if(bypass){b->scoreStep=-1;return (Pair){0};}
    }else if(selected!=b->selected){
        if(!selected){
            b->oldL=b->l;b->oldR=b->r;b->tail=192;
            memset(b->voices,0,sizeof b->voices);
        }
        b->selected=selected;b->level=mix;
    }
    if(!selected && !b->tail)return (Pair){0};
    if(selected && (b->read<b->count || b->answer.next)){
        while(b->read<b->count && b->queue[b->read].offset<=b->elapsed){
            DuoCue q=b->queue[b->read++];
            duo_trigger(b,q,mode);
            if(b->limitAt)duo_limit(b,b->limitFrom,b->limitAt-b->elapsed);
            if(b->active->events[q.index].part[1].pcm){
                for(int k=b->read;k<b->count;k++){
                    DuoCue next=b->queue[k];
                    if(b->active->events[next.index].part[1].pcm){
                        if(next.offset>b->elapsed)duo_limit(b,DuoVocal,next.offset-b->elapsed);
                        break;
                    }
                }
            }
        }
        DuoAnswer*a=&b->answer;
        if(a->next && b->elapsed>=a->offset){
            const DuoClip*c=a->next;
            if(b->follow<100 && mode!=1 && drum>0 && mix>0){
                double speed=c->rate*(a->lane?b->pitchB:b->pitchA);
                DuoReader*v=&b->voices[DuoDrums+(a->head++%DuoAnswers)];
                *v=(DuoReader){c,0,(int)((c->n-1)/speed),speed,a->level,192};
                if(b->limitAt && b->limitFrom==0)duo_limit(b,0,b->limitAt-b->elapsed);
            }
            a->next=NULL;
        }
        b->elapsed++;
    }
    float x=0,y=0,vx=0,vy=0;
    for(int j=0;j<DuoCount;j++){
        DuoReader*v=&b->voices[j];if(!v->clip)continue;
        if(j>=DuoDrums && j<DuoVocal && b->follow==100 && v->duration-v->age>288){
            v->duration=v->age+288;v->fade=288;
        }
        const DuoClip*c=v->clip;
        double pos=v->age*v->speed;int i=(int)pos,left=v->duration-v->age;
        if(i+1>=c->n||left<1){v->clip=NULL;continue;}
        float f=pos-i,env=fminf(1.f,fminf(v->age/(j==DuoVocal?32.f:7.f),(left-1)/(float)v->fade));
        float g=v->gain*env*env*(3-2*env);
        g*=j==DuoVocal?voice:drum;
        const float*p=c->pcm+i;
        float l=g*(p[0]+(p[1]-p[0])*f);p+=c->n;
        float r=g*(p[0]+(p[1]-p[0])*f);
        if(j==DuoVocal){vx=l;vy=r;}else{x+=l;y+=r;}
        if(++v->age>=v->duration)v->clip=NULL;
    }
    b->level+=.03f*(mix-b->level);
    if(fabsf(mix-b->level)<.00001f)b->level=mix;
    // A muted dry copy cannot mask or soften the score's attack.
    float support=duo_support(b,dry,x*b->level,y*b->level);
    if(b->bed.gain!=1) support=1-b->bed.gain*(1-support);
    b->l=(vx+x*support)*b->level;
    b->r=(vy+y*support)*b->level;
    if(b->tail){
        float g=b->tail--/192.f;
        g=g*g*(3-2*g);
        b->l+=b->oldL*g;b->r+=b->oldR*g;
    }
    return (Pair){return_level(0,b->l),return_level(0,b->r)};
}
