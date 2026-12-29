#pragma once
// TPT peaking EQ. A point carries its whole position and bandwidth in one
// atomic word, independent of the two other gestures and the DJ sweep.
typedef struct {
    _Atomic uint64_t control;
    uint64_t applied;
    DJPole lane[2];
    FXRamp g,k,m;
    float a1,a2,a3;
} EQBell;
typedef struct {
    EQBell band[3];
    _Atomic int amount;
    DeBoom boom;
    unsigned enabled;
} DeckEQ;
static inline uint64_t eq_pack(int hz,int db,int q){
    return (uint64_t)dj_clamp(hz,25,18500) |
        (uint64_t)(dj_clamp(db,-120,120)+120)<<16 |
        (uint64_t)dj_clamp(q,30,1000)<<24;
}
static inline int eq_hz(uint64_t c){return (int)(c&65535);}
static inline int eq_db(uint64_t c){return (int)(c>>16&255)-120;}
static inline int eq_q(uint64_t c){return (int)(c>>24);}
static inline void eq_coefficients(EQBell*f){
    float g=f->g.value;
    f->a1=1.f/(1.f+g*(g+f->k.value));
    f->a2=g*f->a1; f->a3=g*f->a2;
}
static inline void eq_target(DeckEQ*e,int bypass,int reset){
    boom_target(&e->boom,bypass ? 0 : e->amount,reset);
    unsigned bits=0;
    for(int i=0;i<3;i++){
        EQBell*f=&e->band[i];
        uint64_t c=atomic_load_explicit(&f->control,memory_order_relaxed);
        if(bypass)c=eq_pack(eq_hz(c),0,eq_q(c));
        if(reset || c!=f->applied){
            f->applied=c;
            float g=tanf((3.14159265359f/SR)*eq_hz(c));
            float a=powf(10.f,eq_db(c)*.0025f);
            float k=100.f/(a*eq_q(c));
            // An idle band has no signal history. Start at its correct
            // frequency, with only the wet contribution fading up.
            int cold=reset || !(e->enabled&(1u<<i));
            fx_target(&f->g,g,cold);
            fx_target(&f->k,k,cold);
            fx_target(&f->m,k*(a*a-1.f),reset);
            if(cold){
                f->lane[0]=f->lane[1]=(DJPole){0};
                eq_coefficients(f);
            }
        }
        if(f->m.left || f->m.value!=0)bits|=1u<<i;
    }
    e->enabled=bits;
}
static inline void eq_init(DeckEQ*e){
    static const int hz[3]={80,750,6800};
    for(int i=0;i<3;i++)atomic_init(&e->band[i].control,eq_pack(hz[i],0,100));
    atomic_init(&e->amount,0);
    eq_target(e,0,1);
}
static inline float eq_sample(const EQBell*f,DJPole*p,float in){
    float v3=in-p->z2, bp=f->a1*p->z1+f->a2*v3;
    float lp=p->z2+f->a2*p->z1+f->a3*v3;
    p->z1=2.f*bp-p->z1; p->z2=2.f*lp-p->z2;
    if(fabsf(p->z1)<1.e-20f)p->z1=0;
    if(fabsf(p->z2)<1.e-20f)p->z2=0;
    return in+f->m.value*bp;
}
static inline void eq_process(DeckEQ*e,float*l,float*r){
    boom_process(&e->boom,l,r);
    if(!e->enabled)return;
    for(int i=0;i<3;i++){
        if(!(e->enabled&(1u<<i)))continue;
        EQBell*f=&e->band[i];
        if(f->g.left || f->k.left){fx_next(&f->g);fx_next(&f->k);eq_coefficients(f);}
        if(f->m.left)fx_next(&f->m);
        if(!f->m.left && f->m.value==0){e->enabled&=~(1u<<i);continue;}
        *l=eq_sample(f,f->lane,*l);*r=eq_sample(f,f->lane+1,*r);
    }
}
