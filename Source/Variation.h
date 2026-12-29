#pragma once

// Free samples and recorded syllables use their own timing. As with loops,
// their plan fits in the saved 31-bit seed. Each step reads a short window on
// a ring of 24 bits. Neighbouring steps share some bits, but not their draw.
// The low 7 bits give distinct starting patterns even for short legacy seeds.
static inline unsigned step_seed(unsigned stamp,int index,int cycle){
    if(index<0 || index>=cycle)return mix(stamp+97871u*(unsigned)index);
    unsigned pos=(unsigned)index*24u/(unsigned)cycle;
    unsigned ring=(stamp>>7)&0xffffffu;
    unsigned local=((ring>>pos)|(ring<<(24-pos)))&63u;
    return mix(((local<<7)|(stamp&127u))+97871u*(unsigned)index);
}

// A small movement changes one neighbourhood, often near the phrase ending.
// The knob controls BOTH frequency and breadth, without changing which
// notes are already playing. No evolving state lives outside the seed.
static int next_variation(unsigned stamp,unsigned tick,int amount){
    if(amount<=0)return (int)stamp;
    if(amount>=100){
        unsigned full=mix(stamp+171u)&0x7fffffffu;
        return (int)(full==stamp?stamp^128u:full);
    }
    double x=.01*amount;
    unsigned roll=mix(stamp+tick*0x9e3779b9u);
    if(rnd(roll,0)>=x*(2.-x))return (int)stamp;
    int width=1+(int)(.5+18*x*x*x);
    int center=(int)(24*rnd(roll,1));
    if(rnd(roll,2)<.40*(1-x))center=16+(int)(8*rnd(roll,3));
    // offset by half a read window to centre the audible change
    unsigned start=(unsigned)(24+center+3-width/2)%24;
    unsigned span=mix(roll+93u)&((1u<<width)-1);
    span|=1u|(1u<<(width-1));
    unsigned flip=((span<<start)|(span>>(24-start)))&0xffffffu;
    return (int)(stamp^(flip<<7));
}

// Rate a bounded set of source slices. Keep the candidates stable across
// knob changes. Relax position, level, onset and colour preferences gradually.
// No global pool switch when the dial crosses a particular value.
static int reorder(const DSP*d,BarGrid grid,int index,int original,double chaos,
                   unsigned seed,int prior,int tails){
    int n=d->nactive;
    if(n<1)return original;
    int next=grid_index(d,grid,(index+1)%grid.cycle);
    int unit=grid.unit;
    const Clip*ref=&d->s[original];
    int pick=original;
    float best=1e6f,wide=(float)(chaos*chaos);
    int begin=(int)(rnd(seed,3)*n);
    int visits=n<12?n:12;
    int carry=prior>=0 && prior+1<d->count && (prior+1)%d->sourceBar &&
              index%unit && !tails ? prior+1:-1;
    // Include the adjacent beats' corresponding subdivision and a possible
    // continuation; take the rest from the entire audible set.
    for(int k=-3;k<visits;k++){
        int at;
        if(k==-3)at=carry;
        else if(k<0)at=tails?-1:original+(k==-2?-unit:unit);
        else if(n<=12)at=d->active[(begin+k)%n];
        else at=d->active[k?(int)(rnd(seed,51+k)*n):begin];
        if(at<0 || at>=d->count || at==original || !d->s[at].audible)continue;
        const Clip*c=&d->s[at];
        float level=fabsf(c->rms-ref->rms)/(.008f+c->rms+ref->rms);
        float phase=!tails && (at-original)%unit ? .32f:0.f;
        float onset=!tails && ((ref->map.n>0)!=(c->map.n>0)) ? .24f:0.f;
        float match=level+.35f*fabsf(c->color-ref->color)+phase+onset;
        if(!tails)match+=timbre_distance(ref->timbre,c->timbre);
        if(at==carry)match-=.32f;
        float score=(at==prior?8.f:0.f)+(at==next?3.f:0.f)+
                    (1-.86f*wide)*match+(.24f+.83f*wide)*(float)rnd(seed,100+at);
        if(score<best){pick=at;best=score;}
    }
    if(pick==prior && original!=prior && ref->audible)return original;
    return pick;
}
