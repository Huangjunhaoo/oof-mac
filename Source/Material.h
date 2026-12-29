#pragma once
#include "MaterialCharacter.h"
#include "MaterialSustain.h"
#include "MaterialSpace.h"

// A recorded clip is triggered by existing drum hits, without a fixed phase.
// Ingest and level analysis run only on the input worker or import thread.
int sprout_material(DSP*d,const float*x,int n,double rate,unsigned pass){
    if(!d || !x || n<16 || n>MaterialSeconds*96000 || !isfinite(rate) || rate<8000 ||
       rate>96000 || n>MaterialSeconds*rate)return 0;
    LiveState*s=&d->live;
    if(!pass && !s->level)return 0;
    if(atomic_exchange(&s->posting,1))return 0;
    int ok=0,order=0;
    DubState*b=&s->dub;
    Material*m=&b->material;
    uint64_t stack=b->stack;
    int layer=pass?dub_layer(b,stack,pass):-1;
    if(layer==DubPasses)goto done;
    DubSlot*slot=dub_claim(b,stack,layer,0,0,&order);
    if(!slot)goto done;
    int idx=(int)(slot-b->slots);
    // Trim idle time before the first attack. Leave up to 1 ms for the ramp.
    float peak=0;
    for(int i=0;i<n;i++)peak=fmaxf(peak,fabsf(live_clean(x[i])));
    if(peak<.0012f)goto unlock;
    int from=0;
    while(from<n && fabsf(live_clean(x[from]))<peak*.075f)from++;
    from=(int)fmax(0,from-rate*.001);
    if(n-from<rate*.012)goto unlock;
    int sustained=material_sustain_end(x+from,n-from,rate);
    int frames=sustained?sustained:n-from;
    if(!sustained && frames>.36*rate)frames=(int)(.36*rate);
    if(!dub_copy(slot,x+from,frames,rate))goto unlock;
    LiveSlot*clip=slot->clip;
    float low=0,p=0;
    double sum=0,bright=0;
    int count=0;
    for(int i=0;i<clip->length;i++){
        float v=clip->data[i];
        p=fmaxf(p,fabsf(v));
        low+=.185f*(v-low);
        if(i<7200 || fabsf(v)>peak*.06f){
            sum+=v*v;bright+=(v-low)*(v-low);count++;
        }
    }
    if(p<.001f || sum<.0001 || count<96)goto unlock;
    // Normalize once per sound, not on each hit. Preserve the envelope;
    // reduce level differences between soft speech, shouts and file imports.
    float rms=(float)sqrt(sum/count);
    slot->gain=fminf(100.f,fminf(.79f/p,.165f/fmaxf(rms,.0001f)));
    slot->color=fminf(1.f,2.8f*(float)sqrt(bright/sum));
    // Characterise the active part only. Silence after a consonant must
    // not make it look like a long vowel. Compare energy, not file length.
    float bass=0,mid=0;
    double full=0,lowEnergy=0,air=0,front=0,tail=0;
    int duration=0;
    for(int i=0;i<clip->length;i++){
        float v=clip->data[i];
        bass+=.048f*(v-bass);
        mid+=.34f*(v-mid);
        full+=v*v;lowEnergy+=bass*bass;air+=(v-mid)*(v-mid);
        if(i<2160)front+=v*v;
        if(i>=4800)tail+=v*v;
        if(fabsf(v)>.11f*p)duration=i+1;
    }
    full=fmax(full,1.e-10);
    slot->body=fminf(1.f,1.27f*(float)sqrt(lowEnergy/full));
    slot->edge=fminf(1.f,2.65f*(float)sqrt(air/full));
    slot->compact=fminf(1.f,.48f*(float)(front/full)+.26f*(1.f-(float)(tail/full))
                          +.44f*fmaxf(0,1.f-duration/10600.f));
    slot->power=rms;
    MaterialCharacter traits=material_character(clip->data,clip->length);
    slot->burst=traits.burst;slot->sustain=traits.sustain;slot->bass=traits.bass;
    slot->noise=traits.noise;slot->tonal=traits.tonal;
    if(sustained)slot->role=MaterialLong;
    else if(slot->edge>.56f && slot->edge>slot->body*1.16f)slot->role=2;
    else if(slot->compact>.57f || (slot->body<.38f && slot->compact>.40f))slot->role=1;
    else slot->role=0;
    slot->material=1;slot->layer=layer;slot->phase=order;slot->bar=FreeSteps;
    if(stack!=b->stack)goto unlock;
    if(!pass){
        slot->group=dub_target(b,stack);slot->token=++m->revision;
        m->preview=slot->token;ok=1;
    }else{
        ok=dub_publish(b,slot,stack,pass);
        if(ok && !b->edit.pass)m->preview=0;
    }
    if(ok && idx>=m->slotLimit)m->slotLimit=idx+1;
unlock:
    atomic_store(&slot->readers,0);
done:
    s->posting=0;
    return ok;
}
void sprout_material_mix(DSP*d,int percent,int solo){
    if(!d)return;
    Material*m=&d->live.dub.material;
    m->mix=percent<0?0:percent>100?100:percent;
    m->solo=solo!=0;
}
void sprout_material_playback(DSP*d,int enabled){
    if(d)d->live.dub.material.paused=!enabled;
}
int sprout_material_hits(DSP*d){return d?d->live.dub.material.hits:0;}

void sprout_material_style(DSP*d,int style){
    if(d)d->live.dub.material.style=(style>=0 && style<=2)?style:1;
}
void sprout_material_density(DSP*d,int percent){
    if(d)d->live.dub.material.density=percent<0?0:percent>100?100:percent;
}
void sprout_material_variation(DSP*d,int percent){
    if(d)d->live.dub.material.variation=percent<0?0:percent>100?100:percent;
}
void sprout_material_spread(DSP*d,int percent){
    if(d)d->live.dub.material.spreadControl=percent<0?0:percent>100?100:percent;
}
void sprout_material_exclude(DSP*d,int mask){
    if(d)d->live.dub.material.excluded=(unsigned)mask&255u;
}
#include "MaterialPhrase.h"
// A fixed threshold per real onset keeps existing notes in place when
// turning up density. Prefer downbeats, then group starts and subdivisions.
// The position hash only breaks ties. It never depends on the render block,
// pass counter or the number of hits that have already been admitted.
static inline int material_accept(const DSP*d,int at,float strength,int style,float stress,float relative){
    const Material*m=&d->live.dub.material;
    int density=m->density;
    if(density==0 || density==100)return density==100;
    int bar=d->v[31],cycle=d->v[12];
    if(cycle>0)at%=cycle;
    unsigned h=(unsigned)at*2654435769u;
    float spread=(h>>16)*(1.f/65536.f);
    float weak=1.f-fminf(1.f,fmaxf(0.f,strength));
    float rank;
    if(bar<=0 || bar==FreeSteps){
        rank=.64f*spread+.36f*weak;
    }else if(at%bar==0){
        rank=.12f*spread;
    }else{
        int unit=d->phrase.unit;
        float bias=group_start(d,at%bar)?.05f:
                   at%unit==0?.17f:unit>=4 && !(at%2)?.37f:.57f;
        rank=bias+.25f*spread+.18f*weak;
    }
    // Give accents a broader dial range even for sparse patterns. A
    // loud syncopation can outrank an ordinary subdivision.
    if(style==2 && bar>0 && bar!=FreeSteps && at%bar!=0){
        float weight=fminf(1.f,fmaxf(stress,relative*.53f));
        if(group_start(d,at%bar))rank=.10f+.36f*spread+.18f*weak;
        else if(stress>=.78f || relative>=1.52f)rank=.22f+.44f*spread+.19f*(1-weight);
        else rank=.57f+.29f*spread+.14f*weak;
    }
    return density>100.f*rank;
}
// At zero density release only the material readers, leaving unrelated
// timed overdubs, the underlying drum and the monitor fader untouched.
static inline void material_quiet(DubState*b){
    if(b->material.density && !b->material.paused)return;
    for(int j=0;j<b->count;j++){
        DubReader*r=&b->voice[j];
        if(r->slot->material && !r->release && r->remaining>192){
            r->release=1;r->remaining=192;
        }
    }
}
int sprout_material_holding(DSP*d){
    return d?atomic_load_explicit(&d->live.dub.material.holding,memory_order_relaxed):0;
}
int sprout_material_last(DSP*d){
    return d?d->live.dub.material.lastRole:-1;
}
// Read metadata only when the palette changes. Pin each slot exactly as
// the audio reader does so an import can never overwrite a counted sound.
int sprout_material_count(DSP*d,int role){
    if(!d || role<0 || role>MaterialLong)return 0;
    DubState*b=&d->live.dub;
    uint64_t stack=b->stack;
    int limit=b->material.slotLimit,total=0;
    for(int i=0;i<limit;i++){
        DubSlot*v=b->slots+i;
        int refs=v->readers;
        if(refs<0 || !atomic_compare_exchange_strong(&v->readers,&refs,refs+1))continue;
        if(v->material && v->role==role && dub_valid(b,v,stack))total++;
        atomic_fetch_sub(&v->readers,1);
    }
    return total;
}

// Let an already decaying short take finish under the next attack. Compare
// two fixed 24 ms windows in the pinned PCM. Never start another repeat,
// prolong a steady syllable, or borrow another slot's source samples.
static void material_handoff(DubReader*r,const DubSlot*next,int gap){
    enum { Window=1152 };
    if(r->fxCount==0 && r->pos>=2*Window){
        const float*x=r->slot->clip->data;
        float onset=0,now=0;
        for(int i=0;i<Window;i++){
            float a=x[i],b=x[r->pos-Window+i];
            onset+=a*a;now+=b*b;
        }
        float decay=character_ramp(2.f*(.75f-now/fmaxf(onset,1.e-10f)));
        if(decay>0){
            // 70 ms at most, shorter for overlapping kicks. Finish before
            // another short hit can reclaim this reader's Spread line.
            float room=1.f-r->slot->bass*(.45f+.28f*next->bass);
            int frames=192+(int)((fminf(3360,.8f*gap)-192)*room*decay);
            r->ring=frames;r->ringStep=1.f/frames;
            if(r->remaining>frames)r->remaining=frames;
            return;
        }
    }
    r->release=1;r->remaining=192;
}

// An observed hit is the only entry point. The meter colours its weight,
// never schedules a new event. Free performances use dynamics alone.
static void material_hit(DSP*d,float strength,float color,int gap){
    DubState*b=&d->live.dub;
    Material*m=&b->material;
    uint64_t stack=b->stack;
    int depth=dub_size(stack),style=m->style;
    if(m->cooldown || !m->mix || b->count==DubVoices || (!depth && !m->preview))return;
    m->cooldown=gap;
    int bar=d->v[31],index=d->v[9];
    float unit=(float)(d->live.step*SR);
    int at=index+(d->frames<.38f*unit);
    int metered=bar!=FreeSteps && bar>0;
    int head=metered && at%bar==0;
    int group=metered && (head || group_start(d,at%bar));
    int beat=metered && at%d->phrase.unit==0;
    float relative=strength/fmaxf(.025f,m->typical>0?m->typical:strength);
    m->typical=m->typical>0 ? .86f*m->typical+.14f*strength:strength;
    float stress=fminf(1,.43f*strength+.34f*fminf(1.f,relative*.82f)
                   +(head?.37f:group?.30f:beat?.12f:0.f));
    float distance=m->age/fmaxf(1.f,metered?unit:6000.f);
    // Compute the full pattern independently of density. Skipping a
    // note must not move the next accent or turn a ghost into a new hit.
    int established=m->hits>0;
    if(m->patternStarted && !group){
        if(style==2 && stress<.78f && relative<1.52f && distance<5.6f)return;
        if(style==1 && !d->cookCount && stress<.43f && relative<.72f && distance<1.8f)return;
    }
    m->age=0;m->patternStarted=1;
    // While paused, keep following the live pattern without launching
    // new readers. Resuming cannot replay a stale transient or a tail.
    if(m->paused || !material_accept(d,at,strength,style,stress,relative))return;
    // Only timbre passes compete for a drum hit. Timed overdubs still
    // play at their recorded positions and do not split a one-bank kit.
    unsigned palette=dub_materials(stack),detail=palette&dub_detail(stack);
    unsigned main=palette&~detail;
    int split=main && detail;
    int strong=metered?(group || (beat && relative>=.72f) || relative>=1.52f)
                       :relative>=1.f;
    int bank=split?!strong:detail!=0;
    unsigned candidates=bank?detail:main;
    int layer=-1;
    if(candidates){
        for(int j=0;j<DubPasses;j++){
            int k=(m->cursor[bank]+j)%DubPasses;
            if(candidates&(1u<<k)){layer=k;break;}
        }
    }
    // One sustained lane can ring through the regular drum strokes. Never
    // stack copies of a long note just because the groove gets busier.
    int held=0;
    for(int j=0;j<b->count;j++)if(b->voice[j].hold && !b->voice[j].release){held=1;break;}
    int limit=m->slotLimit;
    // A removed or replaced take must not leave a silent waiting period
    // for the new palette. Pin before inspecting its generation.
    if(m->lastLong>=0){
        DubSlot*prior=b->slots+m->lastLong;
        int refs=prior->readers;
        if(refs>=0 && atomic_compare_exchange_strong(&prior->readers,&refs,refs+1)){
            if(!prior->material || prior->role!=MaterialLong || !dub_valid(b,prior,stack))
                m->lastLong=-1;
            atomic_fetch_sub(&prior->readers,1);
        }
    }
    // Keep the strongest short, a fresh sustain and the last sustain
    // separately. A very close spectral match cannot win every long turn.
    typedef struct { DubSlot*slot; float cost; int rank; } Choice;
    Choice choice[3]={0};
    int sustainTurn=0;
    // In a straight quarter-note pattern there may be no offbeats at all.
    // Let a held detail answer on an ordinary late beat, never an accent.
    int lateAnswer=style==1 && split && !bank && metered && !group && beat &&
                   relative<1.25f && distance>=3.45f && at%bar>=.65f*bar;
    MaterialSpace space={0};
    int hasShort=0;
    float sixteenth=d->ticks!=DeckNormalTicks && d->stepFrames>0 ? (float)d->stepFrames:SR*150.f/fmaxf(400,d->v[0]);
    // Weight is strongest at group boundaries. Short, bright material can
    // articulate close-spaced notes. Select from the actual clips present.
    float depthAim=fminf(1.f,.51f*stress+.38f*(1.f-color)+(group?.20f:0.f));
    float edgeAim=fminf(1.f,.69f*color+.32f*(1.f-stress)+(!beat && metered?.095f:0.f));
    float snapAim=fminf(1.f,.19f+.43f*(1.f-stress)+.23f*color+
                       (distance<1.62f && established?.24f:0.f));
    for(int i=0;i<limit;i++){
        DubSlot*v=b->slots+i;
        int refs=v->readers;
        if(refs<0 || !atomic_compare_exchange_strong(&v->readers,&refs,refs+1))continue;
        int sustained=v->role==MaterialLong;
        int answer=lateAnswer && sustained && v->group!=bank;
        // Filter before scoring, including when this bank contains only
        // sustains. In original order a resting layer can yield to a short
        // from the same bank, but cannot recruit a different long layer.
        if(v->material && (!split || v->group==bank || answer) &&
           (!sustained || (!held && (style || v->layer==layer) &&
                           material_long_ready(m,sixteenth,bar,i))) && dub_valid(b,v,stack)){
            if(v->role!=MaterialLong)hasShort=1;
            float score;
            int rank=0;
            if(!style){
                score=fabsf(v->color-color)+(i==m->lastSlot?.44f:0.f)
                    +(v->layer==layer?0.f:2.f)
                    +.012f*((v->phase+24-m->ordinal)%24);
            }else{
                float energy=v->power/(v->power+.047f);
                float repeatCost=group?.055f:(i==m->lastSlot?.31f:.085f);
                score=.38f*fabsf(v->body-depthAim)+.36f*fabsf(v->edge-edgeAim)
                    +.34f*fabsf(v->compact-snapAim)+.16f*fabsf(energy-stress)
                    +(v->layer==layer ? 0.f:.105f)
                    +((i==m->lastSlot || i==m->olderSlot) ? repeatCost:0.f)
                    +.002f*((v->phase+24-m->ordinal)%24);
                if(style==1 && v->role==MaterialLong){
                    if(!space.minimum){
                        space=material_space(d,gap);
                        sustainTurn=material_sustain_turn(m,space,sixteenth,bar,at,split,bank,beat,
                                                          (unsigned)d->performance);
                    }
                    if(answer && (!sustainTurn || space.next<3.45f)){
                        atomic_fetch_sub(&v->readers,1);continue;
                    }
                    rank=sustainTurn?(answer?1:2):-1;
                    float fit=fminf(8,v->clip->length/sixteenth);
                    float room=fmaxf(4,fminf(space.next,space.accent));
                    score+=.055f*fabsf(fit-room);
                }else if(v->role==MaterialLong)score+=head?-.40f:group?-.21f:!metered?.08f:beat?.14f:.48f;
                else if(group && v->role==0)score-=.155f;
                else if(!beat && color>.5f && v->role==2)score-=.11f;
                else if(distance<1.62f && established && v->role==1)score-=.105f;
            }
            Choice*pick=&choice[sustained?(i==m->lastLong?2:1):0];
            if(!pick->slot || rank>pick->rank || (rank==pick->rank && score<pick->cost)){
                if(pick->slot)atomic_fetch_sub(&pick->slot->readers,1);
                *pick=(Choice){v,score,rank};continue;
            }
        }
        atomic_fetch_sub(&v->readers,1);
    }
    Choice*pick=&choice[choice[1].slot?1:2];
    if(choice[0].slot && (!pick->slot || pick->rank<0 ||
       (!pick->rank && choice[0].cost<=pick->cost)))pick=&choice[0];
    DubSlot*best=pick->slot;
    if(!best)return;
    for(int k=0;k<3;k++)if(choice[k].slot && choice[k].slot!=best)
        atomic_fetch_sub(&choice[k].slot->readers,1);
    int selected=(int)(best-b->slots);
    MaterialCell edit={0};
    int active=best->layer>=0 && !(m->excluded&(1u<<best->layer));
    unsigned spread=active?m->spreadControl:0;
    int variation=active?m->variation:0;
    int part=(int)fmin(3.,fmax(0.,4.*(1.-d->frames/fmax(1.,unit))));
    int64_t clock=4*d->live.tick+part;
    if(variation){
        MaterialForm*f=&m->form;
        if(!f->started)material_bar(f,d->v[6],(unsigned)d->performance);
        int accepted=material_plan(f,best,variation,split,head,index<0?0:index,
                    bar>0?bar:FreeSteps,part,clock,d->patternIndex,&edit);
        if(!accepted){
            atomic_fetch_sub(&best->readers,1);
            return;
        }
    }
    if(best->role!=MaterialLong)for(int j=0;j<b->count;j++){
        DubReader*r=&b->voice[j];
        // Respond to actual short hits, including ones added by a fill.
        // Leave long notes connected and preserve each take's dry waveform.
        if(r->hold && style==1 && !r->release && b->gain[best->group].value>0){
            float dip=(.12f+.26f*fminf(1,strength))*b->gain[best->group].value;
            r->dipTarget=fmaxf(r->dipTarget,dip);
        }
        if(r->slot->material && !r->hold && !r->release && !r->ring && r->remaining>192)
            material_handoff(r,best,gap);
    }
    float velocity=.42f+.58f*fminf(1,sqrtf(fmaxf(0,strength)));
    if(style)velocity*=fminf(1.10f,(style==2?.65f:.80f)+(style==2?.45f:.28f)*stress);
    b->voice[b->count++]=(DubReader){.slot=best,.remaining=best->clip->length,.velocity=velocity};
    DubReader*reader=&b->voice[b->count-1];
    int longLimit=0;
    if(best->role==MaterialLong){
        // Keep at least one quarter note available under a busy groove.
        // The original duration and the two-beat cap still apply.
        float beats=style==1 && hasShort?fmaxf(4,space.accent):8;
        longLimit=(int)lroundf(beats*sixteenth);
        m->longAge=0;m->lastLong=selected;
    }
    if(edit.depth){
        float span=longLimit?fminf(longLimit,reader->remaining):unit;
        material_fx_begin(reader,edit.depth,edit.seed,span,edit.effect,edit.count);
    }
    if(spread){
        unsigned position=d->v[6] ? 4u*(unsigned)index+part+65536u*d->patternIndex:(unsigned)clock;
        unsigned seed=(unsigned)d->performance+position*65729u;
        SpreadPhrase gesture=spread_phrase(head,group,beat);
        gesture.limit=longLimit;
        material_spread_begin(m,reader,spread,seed,gesture);
    }
    if(longLimit){
        if(reader->remaining>longLimit)reader->remaining=longLimit;
        reader->hold=reader->remaining;
    }
    m->olderSlot=m->lastSlot;m->lastRole=best->role;
    m->lastSlot=selected;m->ordinal=(best->phase+1)%24;
    if(best->group==bank)m->cursor[bank]=(layer+1)%DubPasses;
    else if(best->layer>=0)m->cursor[best->group]=(best->layer+1)%DubPasses;
    atomic_fetch_add(&m->hits,1);
}
// A loop's grid cuts can fall in silence or inside a tail. Detect strong
// rises in the real, time-stretched stereo signal before replies and FX.
// A bin lasts 2 ms. No trigger waits for the next grid line.
static inline void material_loop(DSP*d,float a,float z,int gap){
    DubState*b=&d->live.dub;
    Material*m=&b->material;
    bin_audio(&m->bin,a,z,&m->prevL,&m->prevR);
    if(++m->frames<BinFrames)return;
    float v=m->bin.peak+1.65f*m->bin.edge;
    m->top=fmaxf(m->top*.9985f,v);
    if(v>fmaxf(.004f,m->top*.105f) && v>m->slow*1.80f &&
       (v>m->floor*1.45f || v>m->previous*2.2f)){
        float color=fminf(1.f,2.15f*m->bin.edge/fmaxf(.0001f,m->bin.peak));
        material_hit(d,v/m->top,color,gap);
    }
    m->slow+=.15f*(v-m->slow);m->floor=fmaxf(v,m->floor*.90f);
    m->previous=v;m->frames=0;m->bin=(Bin){0};
}
