#pragma once

static inline void publish_cursor(DSP*d,int64_t frame,const DuoBus*singer){
    uint64_t id=d->cursorSerial+1;
    CursorSlot*s=&d->cursors[id%CursorSlots];
    s->serial=0;
    s->frame=frame;
    s->plan=d->activePlan;
    s->accentPhase=d->accentBar;s->styleMeasure=d->styleMeasure;s->thin=d->v[27];
    s->fillStage=d->v[29];s->fillLeft=d->v[30];
    s->unisonToken=singer->observed>>2;
    s->unisonStep=singer->scoreStep;
    s->unisonBar=singer->localBar;
    s->pulse=d->v[9];s->clip=d->v[10];
    s->signature=d->v[MeterActive];s->bar=d->v[31];s->cycle=d->v[12];
    // Include the fractional sample carried by the render clock. Publishing
    // the boundary with this cursor avoids using a future queued bar.
    const int size=s->bar,left=size>0 ? size-s->pulse%size : 1;
    s->nextBarFrame=frame+(int64_t)ceil(d->frames+(left-1)*d->stepFrames);
    s->stepFrames=d->stepFrames;
    s->gridTick=d->gridTick;s->ticks=d->ticks;s->borrowed=d->home.period!=0;s->frameOffset=d->stepFrames-d->frames;
    s->position=d->patternIndex;s->count=pattern_count(d->activePlan);
    s->origin=d->activeOrigin;s->barOffset=d->sourceOffset;
    // Use exactly the same jumps across a donor bar as the renderer.
    // With shuffle on, this line and the actual clip highlight may differ.
    s->source=!d->v[11] && !d->cookCount && d->count>0 ?
        (d->v[13]?(d->sourceOffset+d->activeOrigin+d->v[9])%d->count:
         recorded_index(d,d->v[9])):-1;
    s->prior=d->accentPrior;s->seed=d->performance;
    s->turn=d->form.valid && !d->v[11] && d->v[1]>0 ? 1+(int)(d->form.lap%4):0;
    // The per-bar pulse starts at zero in each alternating measure.
    // Use the very same full turn the phrase scheduler is developing.
    s->turnLength=s->turn?d->form.length:0;
    s->turnStep=s->turn?d->form.length-1-d->form.remaining:0;
    s->serial=id;
    d->cursorSerial=id;
}
int sprout_cursor(DSP*d,int64_t frame,SproutCursor*out){
    if(!d || !out || frame<0)return 0;
    uint64_t end=d->cursorSerial;
    for(uint64_t id=end;id && end-id<CursorSlots;id--){
        const CursorSlot*s=&d->cursors[id%CursorSlots];
        if(s->serial!=id)break;
        int64_t start=s->frame;
        if(start>frame)continue;
        SproutCursor cur={.frame=start,.tick=(int64_t)(id-1),.plan=s->plan,.accentPhase=s->accentPhase,.styleMeasure=s->styleMeasure,.thin=s->thin,
            .fillStage=s->fillStage,.fillLeft=s->fillLeft,
            .nextBarFrame=s->nextBarFrame,.stepFrames=s->stepFrames,
            .ticks=s->ticks,.borrowed=s->borrowed,.gridTick=s->gridTick,.frameOffset=s->frameOffset,
            .pulse=s->pulse,.clip=s->clip,.unisonStep=s->unisonStep,.unisonBar=s->unisonBar,.signature=s->signature,.bar=s->bar,.cycle=s->cycle,
            .position=s->position,.count=s->count,.origin=s->origin,.barOffset=s->barOffset,
            .prior=s->prior,.seed=s->seed,.source=s->source,.turn=s->turn,
            .turnStep=s->turnStep,.turnLength=s->turnLength};
        cur.unisonFrame=start;cur.unisonToken=s->unisonToken;
        if(s->serial!=id)break;
        *out=cur;
        return 1;
    }
    return 0;
}
int sprout_cursor_pending(DSP*d,uint64_t plan){return d && d->pendingPlan!=plan;}

// A file's musical start can lie after a pickup. Rotate slice lookup,
// never the PCM or transport. This is independent of the A/B meter link.
void sprout_set_origin(DSP*d,int clip,int running){
    if(!d || d->cookCount || d->v[11] || clip<0 || clip>=d->count)return;
    d->requestedOrigin=clip;
    if(!running && d->activeOrigin!=clip){
        d->activeOrigin=clip;
        d->accent.slot=0;
    }
}
int sprout_active_origin(DSP*d){return d?d->activeOrigin:0;}
