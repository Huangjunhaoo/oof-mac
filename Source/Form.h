#pragma once

// A snapshot must be sufficient to replay a particular turn. Keep the
// seven-bit identity and assign six bits to each region of the phrase.
// The upper word holds four two-bit playing instructions. This lets Q/R
// reproduce the dynamics too, without consulting either lane's history.
typedef struct {int start,length,ending,measure;} FormSpan;
static FormSpan form_span(const DSP*d,BarGrid g,uint64_t plan,int pos){
    int start=0,length=g.cycle,unit=g.unit,beats=g.beats,mask=g.mask;
    if(is_pattern(plan)){
        int n=pattern_count(plan);
        length=0;
        for(int j=0;j<n;j++){
            int sig=d->meterBook[meter_id(plan,j)];
            unit=sig_unit(sig);beats=sig_beats(sig);mask=sig_mask(sig);
            if(j==pos)start=length;
            length+=beats*unit;
        }
    }
    // In 2+2+3, place the turnaround in the three. In 3+2+2, put it
    // in the final two. Never move it into a prior bar of a mixed plan.
    int tail=unit;
    if(mask>1){
        for(int j=beats-1;j>0;j--)if(mask&(1<<j)){tail=(beats-j)*unit;break;}
    }else if(unit==2 && beats>=5)tail=2*unit;
    if(mask<=1 && beats>0 && unit>0 && length>beats*unit && !is_pattern(plan)){
        // Let a longer take keep its own phrasing until its final bar.
        int bar=beats*unit;
        if(length%bar==0){
            int aligned=(length/(4*unit))*unit;
            if(aligned>tail)tail=bar<aligned?bar:aligned;
        }
    }
    int ending=length-tail;
    if(ending<1)ending=1;
    return (FormSpan){start,length,ending,is_pattern(plan)?pos:0};
}
static inline int form_zone(int at,FormSpan span){
    return at>=span.ending?3:3*at/span.ending;
}
static inline unsigned form_seed(unsigned stamp,int index,FormSpan span){
    int at=span.start+index;
    unsigned zone=form_zone(at,span);
    unsigned local=(stamp>>(6*zone))&0x1f80u;
    return mix((local|(stamp&127u))+97871u*(unsigned)at);
}
static inline unsigned stroke_seed(unsigned stamp,int index,int cycle,int tails,FormSpan span){
    return tails?step_seed(stamp,index,cycle):form_seed(stamp,index,span);
}
static unsigned new_region(unsigned motif,unsigned draw,int zone){
    return motif^((1u+draw%63u)<<(7+6*zone));
}
// Look at the end of the actual take. In a mixed plan, pattern_bar
// advances by one source measure per entry, even when the target meter
// is longer. No sample analysis, allocation, or preview rendering here.
static unsigned answer_seed(const DSP*d,unsigned motif,unsigned draw,FormSpan span){
    if(!d->count || !d->sourceBar || !d->nactive)return motif;
    BarGrid g=playing_grid(d);
    int offset=0;
    uint64_t plan=d->activePlan;
    if(is_pattern(plan)){
        int last=pattern_count(plan)-1;
        g=meter_grid(d,d->meterBook[meter_id(plan,last)]);
        g.cycle=g.beats*g.unit;
        offset=span.length-g.cycle;
        int bars=(d->sourceSteps+d->sourceBar-1)/d->sourceBar;
        g.offset=((d->sourceOffset/d->sourceBar+last)%bars)*d->sourceBar+d->activeOrigin;
    }
    // Rank up to eight sounding slots. Let a little answering stroke
    // stand out against a steady group head and low drum. A rest has
    // no vote, even if it occupies the last subdivision of the phrase.
    struct {int at; double lift,anchor,home,keep;} slot[8];
    int n=0;
    for(int at=span.length-1;at>=span.ending && n<8;--at){
        int i=at-offset;
        const Clip*c=&d->s[grid_index(d,g,i)];
        if(!c->audible)continue;
        unsigned home=form_seed(motif,at-span.start,span);
        double bass=c->timbre.low*c->timbre.confidence;
        double weight=.54*c->weight+.22*bass;
        if(grid_start(g,i) || at==span.ending)weight=fmax(.88,weight);
        else if(i%g.unit==0)weight=fmax(.48,weight);
        slot[n].at=at;
        slot[n].lift=(n==0?1.5:1.)*(1.-weight);
        slot[n].anchor=weight;
        slot[n].home=rnd(home,2);
        slot[n].keep=rnd(home,1);
        ++n;
    }
    if(!n)return motif;
    unsigned best=motif;
    double score=-1e9;
    // Score the same five draws regardless of density and shuffle.
    // Tweaking either knob must not recompose the next phrase.
    for(int k=0;k<5;k++){
        unsigned choice=new_region(motif,mix(draw+k*37u),3);
        double value=0;
        for(int j=0;j<n;j++){
            unsigned s=form_seed(choice,slot[j].at-span.start,span);
            double interest=rnd(s,2),keep=rnd(s,1);
            double delta=fabs(interest-slot[j].home);
            value+=slot[j].lift*(delta+.42*(1.-interest)+.17*(1.-keep))
                   -slot[j].anchor*(.50*delta+.28*fabs(keep-slot[j].keep));
        }
        if(value>score){best=choice;score=value;}
    }
    return best;
}

// A and B share a tick grid, not their local speeds or random state.
// tick(A) precedes tick(B) by exactly one call. At a common start the
// leader has consumed this tick already, the follower has not.
static int dialogue(const DSP*d){
    return d && plays_rhythm(d) && !d->v[11] && !d->v[6] && d->v[3]>0 && d->v[1]>0 && d->form.valid;
}
// With a steady partner there is no need to wait for a fourth-turn
// ending to speak. A distinct call can invite a middle-of-the-bar answer.
static int fixed_call(const DSP*peer){
    if(!peer || !plays_rhythm(peer) || !peer->v[1] || peer->v[3])return 0;
    const DrumHistory*h=&peer->heard;
    int n=h->group<8?h->group:8;
    if(n<3 || h->size<n)return 0;
    float top=0,low=1.e5f;
    int hits=0;
    for(int i=1;i<=n;i++){
        float a=h->ring[(h->head+ListenSteps-i)%ListenSteps].power;
        top=fmaxf(top,a);low=fminf(low,a);
        if(a>.08f)hits++;
    }
    return hits>=2 && top-low>.10f;
}
static int develop(DSP*d,const DSP*leader,FormSpan span,unsigned stamp,int amount){
    LoopForm*f=&d->form;
    unsigned lap=++f->lap,phase=lap%4,draw=mix(f->motif+lap*0x9e3779b9u);
    f->answer=f->editable=0;
    // Widen the conversation before redrawing the entire motif. With
    // both lanes turned up, trade broad gestures even on dense material.
    double x=.01*amount,freedom=fmax(0.,(x-.50)*2.);
    // Gradually open all four regions. Preserve some home statements
    // right up to the end of the dial. At maximum every turn is fresh.
    if(amount>=100 || rnd(draw,8)<freedom*(1.65-.65*freedom)){
        unsigned fresh=(unsigned)next_variation(stamp,d->idx,100);
        f->editable=15;
        if(!phase || amount>=100)f->motif=fresh;
        return (int)fresh;
    }
    unsigned base=f->motif;
    if(!phase){
        // Resolve to the motif. On later phrases let a single internal
        // subdivision group become part of the next statement.
        if(lap>4 && rnd(draw,9)<x*.72)base=new_region(base,draw,1+(int)(draw&1));
        f->motif=base;
        return (int)base;
    }
    const DSP*peer=leader?leader:d->partner;
    int together=0,occupied=0;
    if(dialogue(peer) && dialogue(d)){
        int remaining=peer->form.remaining+(leader?1:0);
        int64_t edge=peer->gridTick+(leader?0:peer->ticks)+(int64_t)remaining*peer->ticks;
        int sameEnd=edge==d->gridTick+(int64_t)span.length*d->ticks;
        together=leader && sameEnd && peer->form.length*peer->ticks==span.length*d->ticks &&
                 peer->form.lap%4==phase;
        occupied=peer->form.answer && sameEnd;
    }
    // On equal cycles B replies on turn two and A closes on turn four.
    // Different lengths keep their own turn, yielding only at a shared end.
    int ending=phase==(together?1:3);
    // A schedules first. Leave the beat leading into B's reply intact
    // as well, so the shuffle's adjacent-hit filter cannot rewrite the
    // start of the handoff as a side effect of a new pickup.
    int handoff=phase==1 && !leader && dialogue(peer) && dialogue(d) &&
                peer->form.remaining==0 && peer->gridTick+peer->ticks==d->gridTick &&
                peer->form.length*peer->ticks==span.length*d->ticks &&
                peer->form.lap%4==0;
    if(ending){
        if(!occupied && rnd(draw,3)<fmin(1.,x*2.65)){
            unsigned reply=answer_seed(d,base,draw,span);
            // A fully silent ending leaves the other lane free to reply.
            if(reply==base)return (int)base;
            base=reply;
            f->answer=1;
            if(rnd(draw,4)<x*x*.95)base=new_region(base,mix(draw+293u),2);
        }
    }else if(!(together && phase==3) && rnd(draw,5)<x*(phase==1?(fixed_call(peer)?2.25:1.27):.46)){
        base=new_region(base,mix(draw+41u),phase==1?1:2);
    }
    if(!(together && phase==3)){
        // Don't wait four turns for the first audible change, particularly
        // with a neutral shuffle setting and a full density mask.
        if(phase==1 && base==f->motif && rnd(draw,15)<(amount-18)*.042)
            base=new_region(base,mix(draw+53u),1);
        if(!handoff && phase!=2 && amount>27 && rnd(draw,16)<(amount-27)*.049)
            base=new_region(base,mix(draw+54u),2);
        if(phase==2 && amount>30 && rnd(draw,18)<(amount-30)*.032)
            base=new_region(base,mix(draw+57u),2);
        if(amount>50 && rnd(draw,17)<(amount-50)*.056)
            base=new_region(base,mix(draw+55u),phase==2?1:0);
    }
    for(int j=0;j<4;j++)if(((base^f->motif)>>(7+6*j))&63u)f->editable|=1<<j;
    // A tiny setting must already breathe. A contour alone need not
    // reshuffle the take. At low depth move one middle accent on turn
    // two and a different one on four, even on a completely even source.
    if(!f->editable && (phase==1 || (phase==3 && !together && !occupied)))
        f->editable=1<<(phase==1?1:2);
    return (int)base;
}
enum { VoicePlain, VoiceSyncopate, VoiceAnswer, VoiceYield };
static inline unsigned phrase_role(unsigned roles,FormSpan span,int index){
    return (roles>>(2*form_zone(span.start+index,span)))&3u;
}
// A lead phrase has a short, strong reply; the accompanying phrase
// keeps a wider space around it. Only the planning stage needs the peer.
// All subsequent reads (including preview and Q) use the stored roles.
static unsigned jazz_exchange(const DSP*,const DSP*,FormSpan,int,int,unsigned);
static unsigned assign_roles(DSP*d,const DSP*leader,FormSpan span,int index,unsigned roles){
    const DSP*peer=leader?leader:d->partner;
    int both=dialogue(d) && dialogue(peer);
    LoopForm*f=&d->form;
    unsigned phase=f->lap%4;
    int bar=d->phrase.beats*d->phrase.unit;
    unsigned common=(d->idx-1u)/(unsigned)bar;
    int at=span.start+index;
    int width=span.length-at<bar?span.length-at:bar;
    for(int i=0;i<width;i++){
        int z=form_zone(at+i,span);
        if(!(f->editable&(1<<z)) || (at+i && form_zone(at+i-1,span)==z))continue;
        unsigned role=VoiceSyncopate;
        if(both){
            // Trade the front and back halves. The bar parity flips on
            // consecutive measures even in a long, four-measure source.
            int first=((common+(leader!=NULL))&1u)==0;
            int front=(i<width/2);
            role=(first==front)?VoiceAnswer:VoiceYield;
            if(f->answer && z==3)role=VoiceAnswer;
        }else if(f->answer || z==3 || phase==1)role=VoiceAnswer;
        else if(phase==2 && z!=0)role=VoiceYield;
        // Decide once per editable region. The stored result also drives
        // the cursor, locked playback, and renders with no partner present.
        if(jazz_style(d->v[15]) && d->v[15]!=JazzTrade && peer &&
           peer->v[1] && plays_rhythm(peer) && plays_rhythm(d) && d->v[1])
            role=jazz_exchange(d,peer,span,at,i,role);
        roles=(roles&~(3u<<(2*z)))|(role<<(2*z))|(1u<<(8+z));
    }
    return roles;
}
// A regular one-bar turn can use its three spare phase bits for a
// dynamic contour and one low-end handoff. Jazz keeps its style phase.
// Like the seed, these are decisions, not real-time ducking: locked
// playback, accent previews and saved Q turns need no partner history.
enum { DuetPlain, DuetSpace, DuetRise, DuetSettle, DuetBass=4 };
static float duet_touch(const DSP*d,BarGrid grid,FormSpan span,int index,unsigned roles,const Clip*c){
    unsigned shape=roles>>12;
    int bar=grid.beats*grid.unit;
    if(!d->v[3] || span.length!=bar || !c->audible)return 1.f;
    float x=.01f*d->v[3],depth=x*(1.6f-.6f*x);
    if(!index){
        if(!(shape&DuetBass))return 1.f;
        float bass=c->timbre.low*c->timbre.confidence;
        return 1.f-.44f*depth*fminf(1.f,bass*1.6f);
    }
    float u=(float)index/bar,scale=1.f;
    switch(shape&3u){
    case DuetSpace: scale=.68f+.17f*(index%grid.unit==0);break;
    case DuetRise: scale=.72f+.46f*u;break;
    case DuetSettle: scale=.66f+.31f*u;break;
    }
    if(grid_start(grid,index))scale=1.f+.3f*(scale-1.f);
    return 1.f+depth*(scale-1.f);
}
static unsigned respond(DSP*,const DSP*,BarGrid,FormSpan,int,unsigned,unsigned,int,unsigned*);
static void advance_form(DSP*d,const DSP*leader,FormSpan span,int index,int boundary,int reset){
    LoopForm*f=&d->form;
    int amount=d->v[3],bar=d->phrase.beats*d->phrase.unit;
    uint64_t old=d->performance;
    unsigned stamp=(unsigned)old,roles=(unsigned)(old>>32);
    if(d->v[6] || amount<=0){
        f->valid=0;
        return;
    }
    // The trade counts real bar lines, independently of loop length.
    // Store the phase of this cycle's first measure rather than the
    // phase of the current cell so locked, saved and previewed turns agree.
    int style=d->v[15];
    unsigned phase=style==JazzTrade || spiritual_style(style)?
        (d->localBars-1u-(unsigned)(span.measure+index/bar))&7u:0;
    // One phase word also suffices for the continuous three-beat wave.
    // Store the loop origin modulo six eighths, including mixed plans.
    if(style==JazzJohn)phase=((d->idx-1u-(unsigned)(span.start+index))/2u)%6u;
    if(!jazz_style(style) && index && span.length==bar)phase=roles>>12;
    if(phase!=(roles>>12)){
        roles=(roles&4095u)|(phase<<12);
        uint64_t aligned=((uint64_t)roles<<32)|stamp;
        if(!atomic_compare_exchange_strong(&d->performance,&old,aligned)){
            f->valid=0;return;
        }
        if(f->last==old)f->last=aligned;
        f->roles=(f->roles&4095u)|(phase<<12);
        old=aligned;
    }
    if(reset || !f->valid || f->last!=old || span.length!=f->length){
        *f=(LoopForm){.valid=1,.motif=stamp,.roles=roles,.last=old,.length=span.length};
    }else if(boundary || !(index%bar)){
        unsigned next=stamp;
        if(boundary){
            next=(unsigned)develop(d,leader,span,stamp,amount);
            roles=f->roles;
        }else if(!f->lap && amount>0 && index==bar && !is_pattern(d->activePlan)){
            // A four-bar take can start answering on bar two. Only write
            // a region that hasn't begun. Never split a mixed-meter cycle.
            int first=form_zone(index-1,span)+1;
            for(int z=first;z<4;z++){
                if(z==first || rnd(stamp,100+z)<(amount-9)*.022){
                    f->editable|=1<<z;
                    if(rnd(stamp,110+z)<(amount-10)*.022)
                        next=new_region(next,mix(stamp+101u*z),z);
                }
            }
        }
        const DSP*peer=leader?leader:d->partner;
        // The fourth-turn return, a handoff reserved for the other
        // lane and a Q snapshot are never made editable by a quote.
        // Reprises wait for the next open region in the original form.
        if(f->editable){
            int remember=f->motif==next && f->editable==15;
            roles=assign_roles(d,leader,span,index,roles);
            if(peer && (amount>=32 || next!=f->motif))
                next=respond(d,peer,playing_grid(d),span,index,next,stamp,f->editable,&roles);
            if(remember)f->motif=next;
        }
        uint64_t choice=((uint64_t)roles<<32)|next;
        if(choice!=old && !atomic_compare_exchange_strong(&d->performance,&old,choice)){
            f->valid=0;
            return;
        }
        f->last=choice;
    }
    f->remaining=span.length-span.start-index-1;
}

// Make weak strokes breathe in pairs. A displaced subdivision is lighter,
// then the pickup tightens towards the next group. No negative scheduling,
// no movement of bar starts, and no extra delay on the monitor path.
typedef struct {int offset;float gain;} Touch;
static Touch loop_touch(BarGrid grid,int index,FormSpan span,unsigned stamp,
                        unsigned seed,double step,double human,double protect){
    int bar=grid.beats*grid.unit,part=index%grid.unit;
    if(!human || !(index%bar))return (Touch){0,1.f};
    int lead=grid_start(grid,index);
    int pickup=part==grid.unit-1 && (grid_start(grid,index+1) || !((index+1)%bar));
    unsigned beat=form_seed(stamp,index-part,span);
    double pocket=.3+.7*rnd(beat,17);
    double weight=lead?.12:pickup?.31:!part?.39:part%2?1.:.58;
    double motion=human*(1.-.76*protect)*weight;
    double lag=.73*pocket+.27*rnd(seed,4);
    double shade=.065+.16*lag+.035*rnd(seed,8);
    if(pickup)shade*=.42;
    return (Touch){(int)(motion*lag*fmin(step*.102,710.)),(float)(1.-motion*shade)};
}
