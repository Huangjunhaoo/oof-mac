#pragma once
// Private project format, version 1. Every word is little-endian, floats are
// IEEE binary32, and PCM is already windowed 48 kHz mono. No pointer, runtime
// pass ID, epoch, preview, replaced take or live reader goes on disk.
#include <float.h>
#ifdef __ARM_FEATURE_CRC32
#include <arm_acle.h>
#endif
enum {
    DubFileID=0x44464f4f, // OOFD
    DubFileLimit=120*1024*1024, DubFileCount=DubPasses*FreeSteps
};
typedef struct {
    uint32_t magic,version,bytes,crc,rate,levels,target,ranks,count;
} DubFileHeader;
typedef struct {
    uint32_t index,layer,phase,bar,material,role,frames;
    float gain,color,body,edge,compact,power,burst,sustain,bass,noise,tonal;
} DubFileEntry;
_Static_assert(__BYTE_ORDER__==__ORDER_LITTLE_ENDIAN__ && FLT_MANT_DIG==24 &&
               sizeof(float)==4 && sizeof(DubFileHeader)==36 && sizeof(DubFileEntry)==72,
               "Dub v1 requires packed 32-bit little endian words");
_Static_assert(DubPasses==8 && FreeSteps==64 && AuditionMax==24 && SR==48000,
               "Review project compatibility before changing layer or clock limits");

// Prefix is checked literally. CRC-32 covers everything following it,
// including all levels, counts, features and samples. Unaligned Data is OK.
static uint32_t dub_file_crc(const unsigned char*data,int bytes){
    uint32_t crc=UINT32_MAX;
    int i=16;
#ifdef __ARM_FEATURE_CRC32
    for(;i+8<=bytes;i+=8){
        uint64_t x;memcpy(&x,data+i,8);crc=__crc32d(crc,x);
    }
#endif
    for(;i<bytes;i++){
        crc^=data[i];
        for(int j=0;j<8;j++)crc=(crc>>1)^((crc&1)?0xedb88320u:0);
    }
    return ~crc;
}
static int dub_file_idle(const LiveState*s){
    return !s->level && !s->posting && !(s->dub.stack&DubEditing) && !s->dub.edit.pass;
}
// Serialized with dub producers on the control thread. Only published takes
// are read. The callback owns playback cursors and never waits on this copy.
static int dub_file_save(DSP*d,unsigned char*out,int bytes){
    if(!d || !dub_file_idle(&d->live))return 0;
    const DubState*b=&d->live.dub;
    uint64_t stack=b->stack,token[DubPasses]={0};
    DubFileHeader h={.magic=DubFileID,.version=1,.bytes=sizeof h,
        .rate=SR,.levels=b->levels,.target=b->target};
    // Each occupied square stores its chronological rank in one nibble.
    for(int i=0;i<DubPasses;i++)if(dub_active(stack)&(1u<<i))
        token[i]=b->versions[i][dub_version(stack,i)].token;
    for(int i=0;i<DubPasses;i++)if(token[i]){
        unsigned rank=1;
        for(int j=0;j<DubPasses;j++)rank+=token[j] && token[j]<token[i];
        h.ranks|=rank<<(4*i);
    }
    unsigned seen=0;
    for(int i=0;i<DubSlots;i++){
        const DubSlot*v=b->slots+i;
        if(!v->token || (unsigned)v->layer>=DubPasses || token[v->layer]!=v->token)continue;
        const LiveSlot*c=v->clip;
        if(!c || !c->data || c->length<1 || c->length>c->capacity ||
           c->length>MaterialSeconds*SR || ++h.count>DubFileCount ||
           v->material!=((dub_materials(stack)>>v->layer)&1u))return 0;
        seen|=1u<<v->layer;
        unsigned size=c->length*sizeof(float),next=h.bytes+sizeof(DubFileEntry)+size;
        if(next>DubFileLimit)return 0;
        if(out){
            if(next>(unsigned)bytes)return 0;
            DubFileEntry e={.index=i,.layer=v->layer,.phase=v->phase,.bar=v->bar,
                .material=v->material,.frames=c->length,.gain=v->gain};
            // Recycled timed slots can retain irrelevant old analysis data.
            if(v->material){
                e.role=v->role;e.color=v->color;e.body=v->body;e.edge=v->edge;
                e.compact=v->compact;e.power=v->power;e.burst=v->burst;
                e.sustain=v->sustain;e.bass=v->bass;e.noise=v->noise;e.tonal=v->tonal;
            }
            memcpy(out+h.bytes,&e,sizeof e);
            memcpy(out+h.bytes+sizeof e,c->data,size);
        }
        h.bytes=next;
    }
    if(seen!=dub_active(stack) || stack!=b->stack || !dub_file_idle(&d->live))return 0;
    if(out){
        if(h.bytes!=(unsigned)bytes)return 0;
        memcpy(out,&h,sizeof h);
        h.crc=dub_file_crc(out,bytes);
        memcpy(out,&h,sizeof h);
    }
    return (int)h.bytes;
}
int sprout_dub_archive_size(DSP*d){return dub_file_save(d,NULL,0);}
int sprout_dub_archive_write(DSP*d,void*out,int bytes){
    if(!out || bytes<(int)sizeof(DubFileHeader) || bytes>DubFileLimit)return 0;
    return dub_file_save(d,out,bytes)==bytes;
}
static int dub_file_valid(const DubFileEntry*e){
    if(e->index>=DubSlots || e->layer>=DubPasses || e->material>1 ||
       e->bar>FreeSteps || e->phase>=e->bar || !e->frames || e->role>MaterialLong ||
       !(e->gain>0 && e->gain<=100))return 0;
    const float traits[]={e->color,e->body,e->edge,e->compact,e->power,e->burst,
                          e->sustain,e->bass,e->noise,e->tonal};
    for(unsigned k=0;k<sizeof traits/sizeof traits[0];k++){
        if(!(traits[k]>=0 && traits[k]<=1) || (!e->material && traits[k]!=0))return 0;
    }
    if(!e->material)return !e->role && e->frames<=LiveSamples && e->gain<=.901f;
    return e->bar==FreeSteps && e->phase<AuditionMax && e->power>0 &&
        (e->role==MaterialLong ? e->frames>=18960 && e->frames<=MaterialSeconds*SR
                               : e->frames>=576 && e->frames<=LiveSamples);
}
// Read only into an unpublished pool. Do not call live_copy or sprout_material:
// those would fade a second time, trim again and reclassify the original sound.
int sprout_dub_archive_read(DSP*d,const void*data,int bytes){
    if(!d || !data || bytes<(int)sizeof(DubFileHeader) || bytes>DubFileLimit ||
       !d->prepared || !dub_file_idle(&d->live) || d->live.rendering || d->live.tick!=-1)return 0;
    DubState*b=&d->live.dub;
    if(b->stack || b->generation || b->material.preview || b->count)return 0;
    const unsigned char*in=data;
    DubFileHeader h;memcpy(&h,in,sizeof h);
    if(h.magic!=DubFileID || h.version!=1 || h.bytes!=(unsigned)bytes || h.rate!=SR ||
       h.target>1 || (h.levels&255)>100 || (h.levels>>8)>100 || h.count>DubFileCount ||
       h.crc!=dub_file_crc(in,bytes))return 0;
    unsigned active=0,ranks=0,rank[DubPasses];
    for(int i=0;i<DubPasses;i++){
        rank[i]=(h.ranks>>(4*i))&15;
        if(!rank[i])continue;
        if(rank[i]>DubPasses || (ranks&(1u<<rank[i])))return 0;
        ranks|=1u<<rank[i];active|=1u<<i;
    }
    unsigned layers=__builtin_popcount(active);
    if(ranks!=((2u<<layers)-2) || layers>h.count || h.count>layers*FreeSteps)return 0;
    // Validate and allocate privately. Nothing becomes visible on a parse or
    // allocation failure. Preserve sparse backing indices for hit tie-breaks.
    typedef struct {DubFileEntry e;LiveSlot*clip;} Part;
    Part*parts=h.count?calloc(h.count,sizeof(Part)):NULL;
    if(h.count && !parts)return 0;
    unsigned seen=0,materials=0,count[DubPasses]={0};
    uint64_t phase[DubPasses][FreeSteps]={0};
    size_t offset=sizeof h;
    for(unsigned j=0;j<h.count;j++){
        DubFileEntry*e=&parts[j].e;
        if(h.bytes-offset<sizeof *e)goto fail;
        memcpy(e,in+offset,sizeof *e);offset+=sizeof *e;
        if(!dub_file_valid(e) || (j && parts[j-1].e.index>=e->index) ||
           b->slots[e->index].clip || e->frames>(h.bytes-offset)/sizeof(float))goto fail;
        unsigned k=e->layer,mask=1u<<k;
        uint64_t on=UINT64_C(1)<<e->phase;
        if(!(active&mask) || ((seen&mask) && !!(materials&mask)!=e->material) ||
           ++count[k]>FreeSteps || (phase[k][e->bar-1]&on))goto fail;
        phase[k][e->bar-1]|=on;
        seen|=mask;if(e->material)materials|=mask;
        unsigned capacity=e->frames>LiveSamples?e->frames:LiveSamples;
        LiveSlot*c=parts[j].clip=calloc(1,sizeof *c+capacity*sizeof(float));
        if(!c)goto fail;
        c->length=e->frames;c->capacity=capacity;c->data=(float*)(c+1);
        size_t size=e->frames*sizeof(float);
        memcpy(c->data,in+offset,size);offset+=size;
        float peak=0;
        for(unsigned t=0;t<e->frames;t++){
            float x=c->data[t];
            if(!(x>=-1 && x<=1))goto fail;
            peak=fmaxf(peak,fabsf(x));
        }
        if(e->material && (peak<.001f || peak*e->gain>.791f))goto fail;
    }
    if(offset!=h.bytes || seen!=active)goto fail;
    for(int i=0;i<DubPasses;i++)if(materials&(1u<<i)){
        if(phase[i][FreeSteps-1]!=((UINT64_C(1)<<count[i])-1))goto fail;
    }
    for(int i=0;i<DubPasses;i++)if(rank[i]){
        b->versions[i][0].token=rank[i];
        // FollowInput reserves multiples of eight for newly armed takes.
        b->versions[i][0].pass=UINT32_MAX-2u*i;
    }
    b->generation=layers;
    for(unsigned j=0;j<h.count;j++){
        const DubFileEntry*e=&parts[j].e;
        DubSlot*v=b->slots+e->index;
        v->clip=parts[j].clip;v->layer=e->layer;v->group=dub_group(e->layer);
        v->token=rank[e->layer];v->phase=e->phase;v->bar=e->bar;
        v->material=e->material;v->gain=e->gain;v->role=e->role;
        v->color=e->color;v->body=e->body;v->edge=e->edge;v->compact=e->compact;
        v->power=e->power;v->burst=e->burst;v->sustain=e->sustain;
        v->bass=e->bass;v->noise=e->noise;v->tonal=e->tonal;
        if(e->material)b->material.slotLimit=e->index+1;
    }
    free(parts);
    b->target=h.target;b->levels=h.levels;dub_levels(b,1);
    b->stack=dub_revision(active|((uint64_t)materials<<DubMaterialShift));
    return 1;
fail:
    for(unsigned j=0;j<h.count;j++)free(parts[j].clip);
    free(parts);
    return 0;
}
