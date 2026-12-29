#pragma once
// A linked, moving bell cut for the ringing part of a drum. The analysis
// filters are sidechains only. No buffering, crossover or look-ahead in
// the direct path. All times and coefficients below are for 48 kHz.
typedef struct {float b,l;} BoomPole;
typedef struct {float a,b,c;} BoomCoeff;
typedef struct {float raw,bass;} BoomPeak;
typedef struct {
    FXRamp amount;
    BoomPole probe[2],bell[2];
    BoomCoeff cut;
    float pre[2],center,depth,goal;
    float raw,low,band,rawSum,lowSum,bandSum;
    BoomPeak peak,prior[8];
    int phase,ms,guard;
} DeBoom;

static inline BoomCoeff boom_coeff(float hz,float damping){
    // tan(pi*f/SR) differs from its argument by <0.006% below 200 Hz.
    float g=(3.14159265359f/SR)*hz;
    float a=1.f/(1.f+g*(g+damping));
    return (BoomCoeff){a,g*a,g*g*a};
}
static inline void boom_target(DeBoom*f,int value,int reset){
    if(value<0)value=0;
    if(value>100)value=100;
    if(reset || (value && !f->amount.left && !f->amount.value)){
        // A fully bypassed lane has no stale filter tail on re-entry.
        *f=(DeBoom){.center=85.f,.guard=38};
        f->cut=boom_coeff(f->center,1.f);
    }
    fx_target(&f->amount,value*.01f,reset);
}
static inline float boom_clean(float x){return fabsf(x)<1.e-18f?0.f:x;}
static inline float boom_filter(BoomPole*p,BoomCoeff k,float x,float *low){
    float u=x-p->l;
    float bp=k.a*p->b+k.b*u,lp=p->l+k.b*p->b+k.c*u;
    p->b=boom_clean(2.f*bp-p->b);
    p->l=boom_clean(2.f*lp-p->l);
    if(low)*low=lp;
    return bp;
}
static inline float boom_unit(float x){return fmaxf(0.f,fminf(1.f,x));}
static inline void boom_observe(DeBoom*f){
    // Check 1 ms peaks against an 8 ms older decaying peak, rather
    // than the preceding sample. This also detects a soft new beater
    // with a few ms of rise over the previous kick's ringing note.
    BoomPeak old=f->prior[f->ms];
    f->prior[f->ms]=f->peak;
    f->ms=(f->ms+1)&7;
    if(f->peak.raw>old.raw*3.2f+1.e-6f || f->peak.bass>old.bass*2.4f+1.e-6f)f->guard=38;
    f->peak.raw=boom_clean(f->peak.raw*.970f);
    f->peak.bass=boom_clean(f->peak.bass*.970f);
    const float tau=.035f;
    f->raw=boom_clean(f->raw+tau*(f->rawSum/48.f-f->raw));
    f->band=boom_clean(f->band+tau*(f->bandSum/48.f-f->band));
    f->low=boom_clean(f->low+tau*(f->lowSum/48.f-f->low));
    f->rawSum=f->bandSum=f->lowSum=0;
    // The two outputs of the probe share a denominator. For a ringing
    // sinusoid |BP|/|LP| = f/f0. The ratio of smoothed stereo energies
    // estimates its center without tracking individual zero crossings.
    float hz=90.f*sqrtf(f->band/(f->low+1.e-12f));
    float bass=f->low+.5f*f->band;
    float share=boom_unit((bass/(f->raw+1.e-7f)-.055f)*6.f);
    float range=boom_unit((hz-21.f)/13.f)*boom_unit((205.f-hz)/55.f);
    float confidence=range*share*boom_unit(bass*2.e6f);
    if(confidence>0){
        f->center+=.12f*(hz-f->center);
        f->cut=boom_coeff(f->center,1.f);
    }
    if(f->guard)f->guard--;
    f->goal=f->guard?0:.84f*confidence;
}
static inline void boom_process(DeBoom*f,float*l,float*r){
    float amount=fx_next(&f->amount);
    if(!amount)return;
    BoomCoeff probe=boom_coeff(90.f,1.41421356f);
    float input[2]={*l,*r},ring[2],low=0,band=0;
    for(int i=0;i<2;i++){
        // Suppress clicks and hats in the pitch estimate only.
        f->pre[i]=boom_clean(f->pre[i]+.033f*(input[i]-f->pre[i]));
        float lp,bp=boom_filter(f->probe+i,probe,f->pre[i],&lp);
        low+=lp*lp;band+=bp*bp;
        ring[i]=boom_filter(f->bell+i,f->cut,input[i],0);
    }
    float power=input[0]*input[0]+input[1]*input[1];
    f->rawSum+=power;f->lowSum+=low;f->bandSum+=band;
    f->peak.raw=fmaxf(f->peak.raw,power);
    f->peak.bass=fmaxf(f->peak.bass,low+band);
    if(++f->phase==48){f->phase=0;boom_observe(f);}
    // Ease into the cut over ~23 ms. Give the next attack its level
    // back in under a millisecond, without stepping the gain.
    float rate=f->guard?.037f:.0009f;
    f->depth=boom_clean(f->depth+rate*(f->goal-f->depth));
    float cut=amount*f->depth;
    *l=input[0]-cut*ring[0];
    *r=input[1]-cut*ring[1];
}
