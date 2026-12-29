#pragma once
// One key-down takes a private dry snapshot on the control thread. Playback
// never holds a palette pin, writes a take, touches the grid, or opens a mic.
enum { AuditionMax=24, AuditionFade=192, AuditionGap=1920, AuditionRest=7680 };
struct DubPreview {
    DubPreview *next;
    int frames,position,ramp;
    _Atomic int release;
    float mono[];
};
typedef struct {
    _Atomic(DubPreview*) pending,retired;
    DubPreview *playing;
    _Atomic int held;
} AuditionBus;

static DubPreview *audition_snapshot(DubState*b,int group,int slot){
    if((unsigned)group>1 || (unsigned)slot>=DubGroupSize)return NULL;
    uint64_t stack=b->stack;
    if(!(dub_positions(stack,group)&(1u<<slot)))return NULL;
    DubSlot*parts[AuditionMax]={0};
    int length=AuditionRest-AuditionGap,n=0;
    int limit=b->material.slotLimit;
    // Playback also pins a candidate briefly. A changing reader count must
    // not make us miss a syllable. Writers use -1 while preparing a slot.
    for(int i=0;i<limit;i++){
        DubSlot*v=b->slots+i;
        int refs=v->readers;
        while(refs>=0 && !atomic_compare_exchange_weak(&v->readers,&refs,refs+1)){}
        if(refs<0)continue;
        if(v->material && v->group==group && v->layer>=0 && dub_valid(b,v,stack) &&
           dub_position(v->layer)==slot && (unsigned)v->phase<AuditionMax &&
           !parts[v->phase]){
            parts[v->phase]=v;
            length+=v->clip->length+AuditionGap;n++;
        }else atomic_fetch_sub(&v->readers,1);
    }
    DubPreview*p=n ? calloc(1,sizeof(*p)+sizeof(float)*length):NULL;
    int at=0;
    for(int i=0;i<AuditionMax;i++)if(parts[i]){
        DubSlot*v=parts[i];
        if(p){
            for(int j=0;j<v->clip->length;j++)p->mono[at++]=v->clip->data[j]*v->gain*.78f;
            at+=AuditionGap;
        }
        atomic_fetch_sub(&v->readers,1);
    }
    if(stack!=b->stack){free(p);return NULL;}
    if(p){p->frames=length;p->position=-AuditionFade;}
    return p;
}
void sprout_preview_free(DubPreview*p){
    while(p){DubPreview*next=p->next;free(p);p=next;}
}
void sprout_preview_release(DubPreview*p){if(p)p->release=1;}
static inline void audition_sample(DubPreview*p,float*l,float*r,int releasing){
    if(releasing){if(p->ramp<=0)return;--p->ramp;}
    else if(p->ramp<AuditionFade)p->ramp++;
    // Crossfade before the first attack, not through it. The saved clips
    // already have short raised-cosine-like ramps at both edges.
    float sample=p->position<0?0:p->mono[p->position];
    if(++p->position==p->frames)p->position=0;
    float t=p->ramp*(1.f/AuditionFade);
    float blend=t*t*(3-2*t);
    if(p->ramp==AuditionFade){*l=*r=sample;}
    else{*l+=blend*(sample-*l);*r+=blend*(sample-*r);}
}
// Stopped playback uses an independent mono output. This pointer is not
// published to the main renderer and can outlive the source palette.
void sprout_preview_mono(DubPreview*p,float*dst,int n){
    if(!dst || n<=0)return;
    memset(dst,0,sizeof(float)*n);
    if(!p)return;
    int releasing=p->release;
    for(int i=0;i<n;i++){
        float right=0;
        audition_sample(p,dst+i,&right,releasing);
    }
}
// At most one producer and one renderer. Only the UI thread frees memory.
static void audition_publish(AuditionBus*b,DubPreview*p){
    if(!p)b->held=0;
    sprout_preview_free(atomic_exchange(&b->pending,p));
    if(p)b->held=1;
    sprout_preview_free(atomic_exchange(&b->retired,NULL));
}
static void audition_reset(AuditionBus*b){
    audition_publish(b,NULL);
    sprout_preview_free(b->playing);b->playing=NULL;
}
// Called once per output block. A new press during a fade queues behind
// the outgoing layer. No callback allocates, locks or waits for a reader.
static DubPreview *audition_sync(AuditionBus*b){
    DubPreview*p=b->playing;
    if(p && (!b->held || b->pending))p->release=1;
    if(p && p->release && !p->ramp){
        // The only concurrent change to retired is an exchange to NULL.
        p->next=b->retired;
        if(!atomic_compare_exchange_strong(&b->retired,&p->next,p)){
            p->next=NULL;b->retired=p;
        }
        b->playing=p=NULL;
    }
    if(!p && b->held)b->playing=p=atomic_exchange(&b->pending,NULL);
    return p;
}
