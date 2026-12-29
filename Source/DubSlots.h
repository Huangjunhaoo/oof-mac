#pragma once
// Bit i means the same physical square throughout a take, independent of
// recording order. Undo can leave a hole without moving or repinning PCM.
static const uint64_t DubEditing=UINT64_C(1)<<DubEditingShift;
static const uint64_t DubLayersMask=(UINT64_C(1)<<DubEditingShift)-1;
static inline unsigned dub_active(uint64_t h){return (unsigned)h&DubActiveMask;}
static inline int dub_size(uint64_t h){return __builtin_popcount(dub_active(h));}
static inline int dub_depth(const DubState*b){return dub_size(b->stack);}
static inline unsigned dub_detail(uint64_t h){return dub_active(h)&~DubGroupMask;}
static inline unsigned dub_materials(uint64_t h){return (h>>DubMaterialShift)&dub_active(h);}
static inline unsigned dub_backups(uint64_t h){return (h>>DubRestoreShift)&dub_active(h);}
static inline unsigned dub_positions(uint64_t h,int group){
    return (dub_active(h)>>(DubGroupSize*group))&DubGroupMask;
}
static inline int dub_group_count(uint64_t h,int group){return __builtin_popcount(dub_positions(h,group));}
static inline int dub_group(int layer){return layer/DubGroupSize;}
static inline int dub_position(int layer){return layer%DubGroupSize;}
static inline int dub_version(uint64_t h,int layer){return (h>>(DubVersionShift+2*layer))&3;}
static inline int dub_last(const DubState*b,uint64_t h){
    int last=-1;uint64_t newest=0;
    for(int i=0;i<DubPasses;i++)if(dub_active(h)&(1u<<i)){
        uint64_t token=b->versions[i][dub_version(h,i)].token;
        if(token>newest){last=i;newest=token;}
    }
    return last;
}
static inline int dub_target(const DubState*b,uint64_t h){
    int group=b->target;
    return dub_group_count(h,group)<DubGroupSize?group:1-group;
}
static inline int dub_phase(const DubSlot*v,int bar){
    int phase=(v->phase*bar+v->bar/2)/v->bar;
    return phase<bar?phase:bar-1;
}
static inline uint64_t dub_change(uint64_t h,int shift,unsigned mask,unsigned value){
    return (h&~((uint64_t)mask<<shift))|((uint64_t)value<<shift);
}
static inline uint64_t dub_revision(uint64_t h){
    return (h&DubLayersMask)|(((h>>DubSerialShift)+1)<<DubSerialShift);
}
static inline int dub_valid(const DubState*b,const DubSlot*v,uint64_t h){
    if(!v->token)return 0;
    int i=v->layer;
    if(i<0)return b->material.preview==v->token;
    return (dub_active(h)&(1u<<i)) && b->versions[i][dub_version(h,i)].token==v->token;
}
// The renderer sees the entire change in one publication. A selected
// undo never retries against a newer recording or falls back to a neighbor.
static int dub_undo_at(DubState*b,uint64_t h,int i){
    if((unsigned)i>=DubPasses || (h&DubEditing) || !(dub_active(h)&(1u<<i)))return 0;
    uint64_t next=dub_revision(h);
    int restore=(dub_backups(h)>>i)&1;
    if(restore){
        next=dub_change(next,DubVersionShift+2*i,3,(dub_version(h,i)+2)%3);
        next=dub_change(next,DubMaterialShift+i,1,(h>>(DubPriorShift+i))&1);
    }else{
        next&=~(UINT64_C(1)<<i);
        next=dub_change(next,DubMaterialShift+i,1,0);
    }
    next=dub_change(next,DubRestoreShift+i,1,0);
    next=dub_change(next,DubPriorShift+i,1,0);
    return atomic_compare_exchange_strong(&b->stack,&h,next)?1+restore:0;
}
static void dub_pop(DubState*b,int clear){
    uint64_t h=b->stack;
    if(!clear){dub_undo_at(b,h,dub_last(b,h));return;}
    while(!atomic_compare_exchange_weak(&b->stack,&h,dub_revision(h)&~DubLayersMask)){}
}

// Rotate three generations at each address: current, previous and staged.
static int dub_install(DubState*b,uint64_t h,DubEdit e){
    int i=e.layer,version=(dub_version(h,i)+1)%3;
    DubVersion*dest=&b->versions[i][version];
    dest->pass=e.pass;dest->token=e.token;
    uint64_t next=dub_revision(h)|(UINT64_C(1)<<i);
    next=dub_change(next,DubRestoreShift+i,1,(dub_active(h)>>i)&1);
    next=dub_change(next,DubPriorShift+i,1,(dub_materials(h)>>i)&1);
    next=dub_change(next,DubVersionShift+2*i,3,version);
    next=dub_change(next,DubMaterialShift+i,1,e.material);
    return atomic_compare_exchange_strong(&b->stack,&h,next);
}
static int dub_begin(LiveState*s,unsigned pass,int group,int slot){
    if(!pass || (unsigned)group>=2 || (unsigned)slot>=DubGroupSize ||
       atomic_exchange(&s->posting,1))return 0;
    DubState*b=&s->dub;
    uint64_t h=b->stack;
    int ok=0,layer=group*DubGroupSize+slot;
    if(h&DubEditing)goto done;
    for(int i=0;i<DubPasses;i++)if(dub_active(h)&(1u<<i)){
        if(b->versions[i][dub_version(h,i)].pass==pass)goto done;
    }
    if(layer<DubPasses && atomic_compare_exchange_strong(&b->stack,&h,h|DubEditing)){
        b->edit=(DubEdit){.token=++b->generation,.pass=pass,.group=group,.position=slot,.layer=layer};
        ok=1;
    }
done:
    s->posting=0;
    return ok;
}
static int dub_finish(LiveState*s,unsigned pass,int commit){
    if(!pass || atomic_exchange(&s->posting,1))return 0;
    DubState*b=&s->dub;
    uint64_t h=b->stack;
    DubEdit e=b->edit;
    int ok=0;
    if(pass==e.pass){
        if((h&DubEditing) && commit && e.clips){
            ok=dub_install(b,h,e);
            if(ok && e.material)b->material.preview=0;
        }
        if(!ok)atomic_fetch_and(&b->stack,~DubEditing);
        b->edit=(DubEdit){0};
    }
    s->posting=0;
    return ok;
}
static int dub_layer(const DubState*b,uint64_t h,unsigned pass){
    if(b->edit.pass)return (h&DubEditing) && pass==b->edit.pass?b->edit.layer:DubPasses;
    for(int i=0;i<DubPasses;i++)if(dub_active(h)&(1u<<i)){
        if(b->versions[i][dub_version(h,i)].pass==pass)return i;
    }
    int group=dub_target(b,h);
    unsigned available=DubGroupMask&~dub_positions(h,group);
    return available?group*DubGroupSize+__builtin_ctz(available):DubPasses;
}

// Producer only. Never recycle an active, restorable or staged clip. Pins
// protect readers that are still fading after a replacement or an undo.
static DubSlot*dub_claim(DubState*b,uint64_t h,int layer,int phase,int bar,int*order){
    int count=0;
    unsigned backups=dub_backups(h);
    DubSlot*slot=NULL;
    for(int i=0;i<DubSlots;i++){
        DubSlot*v=b->slots+i;
        int active=dub_valid(b,v,h);
        int staged=v->token && v->layer>=0 && v->token==b->edit.token;
        int prior=v->layer;
        int backup=v->token && prior>=0 && (backups&(1u<<prior)) &&
            b->versions[prior][(dub_version(h,prior)+2)%3].token==v->token;
        if(active || staged || backup){
            if(layer>=0 && v->layer==layer && (b->edit.pass?staged:active)){
                if(!order && dub_phase(v,bar)==phase)goto reject;
                count++;
            }
        }else if(!slot){
            int unused=0;
            if(atomic_compare_exchange_strong(&v->readers,&unused,-1)){
                slot=v;slot->token=0;
            }
        }
    }
    if(!slot)return NULL;
    if(count>=(order?24:FreeSteps))goto reject;
    if(order)*order=count;
    return slot;
reject:
    if(slot)atomic_store(&slot->readers,0);
    return NULL;
}
// Only a producer holding the exclusive (-1) pin may resize this allocation.
// A single block moves with the layer, including its undo generation. Keep
// the fixed-size real-time input queue independent of long material.
static int dub_copy(DubSlot*slot,const float*x,int n,double rate){
    int frames=(int)lround(n*(double)SR/rate);
    if(frames<1 || frames>MaterialSeconds*SR)return 0;
    int capacity=frames>LiveSamples?frames:LiveSamples;
    LiveSlot*clip=slot->clip;
    if(!clip || clip->capacity!=capacity){
        clip=realloc(clip,sizeof(*clip)+capacity*sizeof(float));
        if(!clip)return 0;
        slot->clip=clip;
        clip->data=(float*)(clip+1);clip->capacity=capacity;
    }
    live_copy(clip,x,n,rate);
    return 1;
}
static int dub_publish(DubState*b,DubSlot*v,uint64_t h,unsigned pass){
    int layer=v->layer;
    if(b->edit.pass){
        if(!(h&DubEditing) || b->edit.pass!=pass || b->stack!=h)return 0;
        v->group=b->edit.group;v->token=b->edit.token;
        b->edit.clips++;b->edit.material|=v->material;
        return 1;
    }
    if(!(dub_active(h)&(1u<<layer))){
        int group=dub_group(layer),position=dub_position(layer);
        v->group=group;v->token=++b->generation;
        return dub_install(b,h,(DubEdit){v->token,pass,group,position,layer,1,v->material});
    }
    v->group=dub_group(layer);
    v->token=b->versions[layer][dub_version(h,layer)].token;
    if(!v->material || (dub_materials(h)&(1u<<layer)))return b->stack==h;
    uint64_t next=h|(UINT64_C(1)<<(DubMaterialShift+layer));
    return atomic_compare_exchange_strong(&b->stack,&h,next);
}
