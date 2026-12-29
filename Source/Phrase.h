#pragma once
static inline void bin_audio(Bin* b,float a,float c,float*pl,float*pr){
    b->peak=fmaxf(b->peak,fmaxf(fabsf(a),fabsf(c)));
    b->edge=fmaxf(b->edge,fmaxf(fabsf(a-*pl),fabsf(c-*pr)));
    *pl=a;*pr=c;
}
static float salience(const DSP*d,BarGrid g,int index,int slot,unsigned origin,unsigned measure){
    const Clip*c=&d->s[grid_index(d,g,index)];
    if(!c->audible)return 0;
    float v=(.53f*c->peak+2.15f*c->rms);
    if(profile_slot(slot) && d->groove[slot].n){
        const Profile*f=&d->groove[slot];
        float level=f->gain[profile_index(f,g,index,origin,measure)];
        if(level>0)v*=accent_limit(level,grid_gain(d,g,index));
    }
    // Musical position only breaks near-ties. Loud syncopations still win.
    if(!(index%g.unit))v*=grid_start(g,index)?1.65f:1.12f;
    return v;
}
// Preserve the most prominent recorded accent of each occupied beat
// before ranking the spare fragments. This prevents a loud roll at the
// end of a bar from removing the entire start. No filling empty beats.
// The cue display can point to an earlier queued bar. Share the ranking
// without inspecting the audio thread's mutable phrase or transport.
static int grid_spare(const DSP*d,BarGrid g,int index,int slot,int depth,unsigned origin,unsigned measure){
    int bar=g.beats*g.unit,base=index-index%bar,at=index-base;
    int size=g.cycle-base;if(size>bar)size=bar;
    int winner[BarSteps/2];for(int j=0;j<BarSteps/2;j++)winner[j]=-1;
    float strength[BarSteps]={0};
    int rank=0,count=0;
    for(int i=0;i<size;i++){
        float score=strength[i]=salience(d,g,base+i,slot,origin,measure);
        if(score<=0)continue;
        count++;
        int*top=&winner[i/g.unit];
        if(*top<0 || score>strength[*top])*top=i;
    }
    if(strength[at]<=0)return 0;
    int lead=at==winner[at/g.unit];
    for(int i=0;i<size;i++){
        int first=i==winner[i/g.unit];
        if(first!=lead){rank+=first;continue;}
        if(strength[i]>strength[at] || (strength[i]==strength[at] &&
            (i%g.unit<at%g.unit || (i%g.unit==at%g.unit && i<at))))rank++;
    }
    int skeleton=count<g.beats ? (count+1)/2:g.beats;
    if(count>=g.beats && count<2*g.beats)skeleton=(count+1)/2;
    int drop=(int)ceilf((count-skeleton)*(depth+1)/9.f);
    return rank<count-drop;
}
static int spare(DSP*d,int index,int slot,int depth){
    return grid_spare(d,playing_grid(d),index,slot,depth,d->idx-1u-(unsigned)d->v[9],d->styleMeasure);
}
static inline float taper(float x){
    x=fmaxf(0,fminf(1,x));return x*x*(3-2*x);
}

// No dry audio ring. The paired improviser only needs the current envelope.
static inline void phrase_observe(DSP*d,float a,float b){
    Phrase*p=&d->phrase;
    if(p->sample<p->observed.span && (d->v[11] || d->cookCount)){
        bin_audio(p->observed.bin+p->sample/BinFrames,a,b,&p->prevL,&p->prevR);
        p->sample++;
    }else{p->prevL=a;p->prevR=b;}
}
