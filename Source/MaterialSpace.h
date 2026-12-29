#pragma once
// Preview only the score. No audio read-ahead, extra attacks or changes to
// the tracks' playback state. Distances use BPM sixteenths even in free time.
typedef struct {
    float next,accent,load,minimum;
    float peaks[8];
} MaterialSpace;

static void material_mark(MaterialSpace*w,float ahead,float strength){
    if(ahead<w->minimum || ahead>=8 || strength<.12f)return;
    int cell=(int)ahead;
    w->peaks[cell]=fmaxf(w->peaks[cell],fminf(1,strength));
    if(strength>.28f)w->next=fminf(w->next,ahead);
    if(strength>.62f)w->accent=fminf(w->accent,ahead);
}

// Each lane has its own current step and bar length. Don't wrap the old
// bar into a new signature or project a metrical grid over a free take.
static void material_lane(MaterialSpace*w,DSP*d,float nominal){
    if(!d || !d->count || d->v[1]<=0 || d->stepFrames<=0)return;
    BarGrid grid=playing_grid(d);
    int index=d->v[9],bar=grid.unit*grid.beats;
    if(index<0 || index>=grid.cycle || bar<1)return;
    float phase=fminf(1,fmaxf(0,1-d->frames/d->stepFrames));
    float ratio=d->stepFrames/nominal;
    uint64_t plan=d->activePlan,performance=d->performance;
    unsigned stamp=(unsigned)performance;
    int boundary=is_pattern(plan) || d->pendingPlan!=plan;
    int until=boundary?bar-index%bar:grid.cycle+1;
    if(boundary)w->accent=fminf(w->accent,(until-phase)*ratio);
    if(d->cookCount){
        // Syllable positions may be fractional. Mirror the actual density
        // draw rather than treating quiet or skipped syllables as obstacles.
        float density=.01f*d->v[1];
        for(int j=0;j<d->cookCount;j++){
            double where=cook_time(d,j,grid.cycle);
            float delta=where-index-phase;
            if(delta*ratio<w->minimum)delta+=grid.cycle;
            if(delta*ratio>=8 || (boundary && delta+phase>=until))continue;
            int at=(int)where;
            float v=d->velocity[j];
            unsigned hash=mix(step_seed(stamp,at,grid.cycle)+4909u*j);
            if(rnd(hash,27)>density+(1-density)*v*v*density)continue;
            if(d->phrase.thin && v<.74f*d->phrase.thin/8.f && !group_start(d,at))continue;
            if(d->s[j].audible || (d->speech && d->v[CookSource]))
                material_mark(w,delta*ratio,v);
        }
        return;
    }
    // Use local planner cursors, just like the accent preview. In a loop,
    // count attacks inside a slice but don't count the tail as a new note.
    int prior=d->priorSource,wait=d->repeatWait,tails=d->v[11];
    FormSpan form=form_span(d,grid,plan,d->patternIndex);
    for(int j=0;j<=8 && (!boundary || j<until);j++){
        int at=(index+j)%grid.cycle;
        float start=(j-phase)*ratio;
        if(start>=8)break;
        int which=d->v[10];
        float shape=1;
        if(j){
            unsigned seed=stroke_seed(stamp,at,grid.cycle,tails,form);
            SlicePlan s=plan_slice(d,grid,at,seed,0,tails,-1,stamp,&prior,&wait,form,(unsigned)(performance>>32));
            if(!s.play || (d->phrase.thin && !spare(d,at,d->v[15],d->phrase.thin)))continue;
            which=s.which;shape=s.shape;
        }else if(tails || d->current.clip<0)continue;
        else which=d->current.clip;
        if((unsigned)which>=(unsigned)d->count)continue;
        const Clip*c=d->s+which;
        if(!c->audible)continue;
        float v=(.42f+.58f*c->weight)*shape;
        if(tails){material_mark(w,start,v);continue;}
        if(c->rise>=0)material_mark(w,start+ratio*c->rise,v);
        for(int k=0;k<c->map.n;k++)
            material_mark(w,start+ratio*c->map.at[k]/c->len,v*.86f);
    }
}

static MaterialSpace material_space(DSP*d,int gap){
    float nominal=d->ticks!=DeckNormalTicks && d->stepFrames>0 ? (float)d->stepFrames:SR*150.f/fmaxf(400,d->v[0]);
    MaterialSpace w={.next=8,.accent=8,.minimum=gap/nominal};
    material_lane(&w,d,nominal);
    material_lane(&w,d->partner,nominal);
    // A and B striking together count once. Nearby notes matter most.
    for(int j=0;j<8;j++)w.load+=w.peaks[j]*(1.f-.1f*j);
    return w;
}

// Leave space between starts, not just between the ends of the samples.
// A short recorded whistle should not restart on every other beat. A new
// timbre can enter sooner than the previous one. The age counter saturates
// at 12 s, so an unusually long or slow bar can never lock this lane out.
static inline int material_long_ready(const Material*m,float step,int bar,int slot){
    if(m->lastLong<0 || m->longAge>=12*SR)return 1;
    float span=bar>0 && bar!=FreeSteps ? fminf(24,bar):16;
    float space=slot==m->lastLong?fmaxf(16,2.f*span):fmaxf(12,1.375f*span);
    // Low densities expose repeats. Give a quiet arrangement extra room
    // without changing the acceptance or timing of the short attacks.
    space+=.5f*span*(1.f-.01f*m->density);
    return m->longAge+.03f*step>=space*step;
}

// Decide when to sustain separately from choosing a timbre. A soft vowel
// cannot win a contest for the closest match to a bright drum transient.
// This function only ranks candidates at an existing, accepted onset.
static int material_sustain_turn(const Material*m,MaterialSpace w,float step,
                                 int bar,int at,int split,int bank,int beat,unsigned salt){
    float since=m->longAge/step;
    int metered=bar>0 && bar!=FreeSteps;
    float span=metered?fminf(16,bar):16;
    float place=metered?(at%bar):since;
    float opening=fminf(w.next,w.accent);
    if(opening>=5.5f)return 1;
    if(!metered)return since>=8 || (since>=4 && opening>=3.5f);

    // The last strong stroke before a run of detail notes may be the
    // main bank's only chance to sustain into the silence after the run.
    if(split && !bank && beat && place>=span*.25f && w.next<4){
        int rest=1;
        for(int i=4;i<8;i++)if(w.peaks[i]>.28f)rest=0;
        if(rest)return 1;
    }
    // Favour an approaching gap over the first available subdivision.
    // Salt is held by Q, and only moves the window within the phrase.
    float turn=floorf(span*(.50f+.20f*rnd(salt,436)));
    if(place>=turn){
        if((!split || bank) && opening<3 && place+3<span){
            int last=0;
            for(int i=1;i<8;i++)if(w.peaks[i]>.28f)last=i;
            if(last>0 && last<=3)return 0;
        }
        return 1;
    }
    // A syncopated pickup with a clear beat ahead is a natural answer.
    if(place>=span*.25f && !beat && opening>=3.5f && w.load<1.9f)return 1;
    // With unequal guide levels the downbeat may be the only main hit.
    // Don't force the first beat after every cooldown if a better ending
    // can be found. Keep a backstop for a bank with no other opportunities.
    float due=m->lastLong<0?span:(split && !bank?2.f:2.5f)*span;
    return (since+.10f>=due || m->longAge>=12*SR) && (beat || bank);
}
