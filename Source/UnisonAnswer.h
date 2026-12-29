#pragma once
// A cue describes the actual chosen slice, AFTER the deck has decided
// density, shuffle, swing and dynamics. No deck audio or return is copied.
typedef struct { float weight,color,delay; int accent; } AnswerPulse;
static AnswerPulse answer_pulse(const DSP*d,double step){
    AnswerPulse none={0};
    if(!d || !d->v[1] || !d->count || d->v[10]<0 || d->v[10]>=d->count)return none;
    const Clip*c=d->s+d->v[10];
    if(!c->audible)return none;
    float level=0,delay=0;
    if(d->v[11]){
        // A one-shot may still be ringing from a previous tick.
        for(int j=0;j<16;j++){
            const Voice*v=d->voices+j;
            if(v->c==c && !v->age && v->left>0 && v->gain>level){
                level=v->gain;delay=v->delay;
            }
        }
    }else{
        const Reader*q=&d->current;
        if(q->clip!=d->v[10] || q->reverse || q->attackTrim>.5f)return none;
        float rise=c->rise;
        if(rise<0 && c->map.n)rise=(float)c->map.at[0]/c->len;
        if(rise<0)return none;
        // A late strike keeps its own swing. A bare continuation of a
        // previous stroke must not turn into a new hit at the grid edge.
        delay=q->delay+rise*step;
        level=q->gain;
    }
    if(level<=0 || delay>=.88*step)return none;
    int unit=d->phrase.unit>0?d->phrase.unit:4;
    int bar=d->v[31],at=bar>0?d->v[9]%bar:d->v[9];
    int beat=at%unit==0;
    int group=beat && (!at || (at/unit<31 && (d->groupMask&(1<<(at/unit)))));
    float prominence=(.18f+.82f*c->weight)*d->groupTarget*level;
    float w=fminf(1.f,prominence*(group?1.18f:beat?1.f:.82f));
    if(w<.14f)return none;
    return (AnswerPulse){w,c->color,delay,(w>.68f && (beat || c->weight>.86f)) || (group && w>.44f)};
}
// One additional voice at most per tick. A clearly articulated beat on
// either deck is preferred to a turn, and a turn to a quiet ghost note.
// Use full natural tails. Responses have their own polyphony so a fast
// passage cannot steal a single reader from the recorded rhythm.
static void answer_tick(DSP*d,DSP*other,const DSP*clock,int mode,float mixLevel,float drum){
    DuoBus*b=&d->duo;
    if(!duo_has_kit(b,mode,mixLevel,drum))return;
    DuoAnswer*a=&b->answer;
    int lock=d->v[6],bar=b->localBar,at=b->position;
    if(!at){
        if(!lock && a->started)a->turn++;
        a->started=1;a->used=0;
    }
    if(!b->scoreStep){a->since=100;a->run=0;a->priorLane=-1;}
    a->since+=1;
    int freeplay=100-b->follow;
    if(freeplay<=0 || a->before<0 || b->count || bar<2)return;
    const Unison*u=b->active;
    DSP*lane[2]={d,other};
    int enabled[2]={0};
    AnswerPulse pulse[2]={{0}};
    double step=clock->stepFrames;
    for(int k=0;k<2;k++){
        if(!(b->route&(k?RouteB:RouteA)) || !u->kit[k].n ||
           !lane[k] || !lane[k]->count || !lane[k]->v[1])continue;
        enabled[k]=1;
        pulse[k]=answer_pulse(lane[k],step);
    }
    if(!enabled[0] && !enabled[1])return;
    unsigned theme=mix((unsigned)d->performance+0x50d34abu+0x9e3779b9u*a->turn);
    unsigned seed=mix(theme+at*9973u);
    // Trade a response when two similarly accented lanes coincide.
    int k=!enabled[0] || (enabled[1] && pulse[1].weight>pulse[0].weight);
    if(enabled[0] && enabled[1] && fabsf(pulse[0].weight-pulse[1].weight)<.10f &&
       pulse[0].accent==pulse[1].accent)k=a->priorLane<0?(int)(seed&1):1-a->priorLane;
    AnswerPulse p=pulse[k];
    double space=fmax(.70,SR*.067/step);
    // Continue a short two-note question into a longer gap. Copy the
    // *performed* interval once, including a triplet or a swung eighth.
    // Accents from the decks always have priority over this suggestion.
    float room=freeplay*.01f;
    double interval=a->prior-a->before,repeat=interval-a->before;
    int answer=!p.accent && interval>=space && interval<=3.25 &&
        repeat>=0 && repeat<1 && repeat+space<a->after &&
        room>=.48f+.39f*(float)rnd(seed,7);
    if(answer)p.delay=(float)(repeat*step);
    else{
        // Accent and colour come from the source; keep sample lead-in
        // and the lane's timing jitter from displacing the scored drum.
        // A deliberate offbeat still gets a binary or ternary slot.
        double x=p.delay/step;
        p.delay=(float)(step*(x<.25 ? 0:x<.59 ? .5:2./3));
    }
    double late=p.delay/step,behind=a->before+late,ahead=a->after-late;
    if(behind<space || ahead<space || a->since+late<space)return;
    int limit=(int)ceil(bar*(.30*room+.11*room*room));
    if(a->used>=limit)return;
    int near=a->since+late<1.55;
    int end=at>=bar-3,lead=ahead>=space && ahead<=1.38;
    float chance=(float)rnd(seed,1);
    int accent=p.accent;
    // Let the original phrase breathe. After a quiet release leave the
    // beginning of the gap open, then allow a restrained pickup back in.
    float hush=fminf(1.f,fmaxf(0.f,(.72f-a->velocity)*2.f));
    if(hush>.64f && behind+ahead>=4 && behind<2.0 && !lead)return;
    // Set a density-dependent entry point, independent of gain. Opening
    // the dial first admits the strongest real accents, then quieter
    // offbeats. Even wide open, avoid a constant sixteenth-note roll.
    float threshold=1.1f;
    if(accent){
        threshold=.035f+.29f*(1-p.weight)+.35f*chance;
        if(near)threshold+=.20f;
    }else if(p.weight>0){
        threshold=.32f+.25f*(1-p.weight)+.33f*chance;
    }
    // A gap of several subdivisions allows a brief answer before the
    // next performed stroke. Vary the figure per measure; never fill
    // before the first note, on a main attack, or over a dense triplet.
    int pickup=answer;
    if(answer)threshold=0;
    if(room>=.53f && behind+ahead>=3.55 && (lead || end)){
        float start=lead?.55f:.74f;
        float turn=start+.36f*(float)rnd(seed,4);
        if(turn<threshold){threshold=turn;pickup=1;}
    }
    if(!accent && !lead)threshold+=.24f*hush;
    if(room<threshold || (near && (a->run>=2 || (!pickup && room<.78f))))return;
    // Leave an occasional empty offbeat in a busy kit, even at 0%.
    if(!accent && !pickup && (chance>.80f || (near && !end)))return;
    const DuoKit*kit=&u->kit[k];
    float color=accent?p.color:pickup?(near?.32f:.79f):.54f+.40f*p.color;
    float force=accent?.72f+.28f*p.weight:pickup?.60f:.27f;
    force*=1.f-.41f*hush;
    const DuoClip*pick=NULL;
    float best=100;
    for(int i=0;i<kit->n;i++){
        const DuoStroke*s=kit->note+i;
        float diff=fabsf(color-s->color)+.56f*fabsf(force-s->force)+.10f*(float)rnd(seed,6+i);
        if(s->sound.peak>.0001f && diff<best){best=diff;pick=&s->sound;}
    }
    if(!pick)return;
    a->offset=(int)fmax(0,fmin(ceil(clock->frames)-1,round(p.delay+clock->frames-step)));
    float response=accent?.49f+.22f*p.weight:pickup?(near?.49f:.37f):.17f+.14f*p.weight;
    a->level=response*(.64f+.36f*fminf(1.f,a->touch*1.3f))*(.93f+.12f*rnd(seed,3))*(1.f-.46f*hush);
    a->next=pick;a->lane=k;a->priorLane=k;
    a->run=near?a->run+1:1;a->used++;a->since=-late;
}
