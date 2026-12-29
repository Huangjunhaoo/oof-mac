#pragma once
// A held multiplier borrows only the local reading clock. Keep a snapshot
// of the undisturbed source phase, not a second audio reader or a buffer.
// All supported periods divide 120, so old and new grids share a boundary
// within one master quarter, including 0.75 versus 1.25.
static inline int return_deck_clock(DSP*d, uint64_t active, int hold){
    const DeckReturn home=d->home;
    if(!home.period || hold==d->ticks)return 0;
    int64_t delta=d->gridTick-home.start;
    if(delta%home.period)return 0;
    unsigned elapsed=(unsigned)(delta/home.period);
    d->idx=home.index+elapsed;
    if(is_pattern(active)){
        // The snapshot names the last step *before* the hold. Reconstruct
        // the previous measure so ordinary downbeat logic can advance it.
        int count=pattern_count(active),span=0,length[8];
        for(int k=0;k<count;k++){
            int sig=d->meterBook[meter_id(active,k)];
            length[k]=sig_beats(sig)*sig_unit(sig);
            span+=length[k];
        }
        if(span>0){
            int64_t prev=home.previous+(int64_t)elapsed;
            int64_t bars=prev/span*count;
            int pos=home.position;
            prev%=span;
            for(int k=0;k<count && prev>=length[pos];k++){
                prev-=length[pos];pos=(pos+1)%count;bars++;
            }
            pattern_bar(d,active,pos,0);
            int sources=(d->sourceSteps+d->sourceBar-1)/d->sourceBar;
            if(sources>0)d->sourceOffset=(int)((home.source+bars)%sources)*d->sourceBar;
            d->v[9]=(int)prev;
        }
    }else if(d->v[12]>0 && d->idx){
        d->v[9]=(int)((d->idx-1u)%(unsigned)d->v[12]);
    }
    d->ticks=home.period;
    d->home=(DeckReturn){0};
    d->accent.slot=0;
    return 1;
}

static inline void borrow_deck_clock(DSP*d,int hold){
    if(!hold || d->home.period || hold==d->ticks || d->ticks!=d->requestedTicks)return;
    d->home=(DeckReturn){.period=d->ticks,.start=d->gridTick,.index=d->idx,
        .previous=d->v[9],.position=d->patternIndex,.source=d->sourceOffset/d->sourceBar};
    d->ticks=hold;
}

