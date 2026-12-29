#pragma once
// Publish both cut amounts and their shared Q as one complete gesture.
enum { DJNeutralQ=15, DJRange=1000 };
static inline int dj_clamp(int x,int lo,int hi){return x<lo?lo:x>hi?hi:x;}
static inline unsigned dj_pack(int low,int high,int q){
    return (unsigned)dj_clamp(low,0,DJRange) |
           ((unsigned)dj_clamp(high,0,DJRange)<<10) |
           ((unsigned)dj_clamp(q,0,100)<<20);
}
static inline int dj_low(unsigned v){return (int)(v&1023u);}
static inline int dj_high(unsigned v){return (int)((v>>10)&1023u);}
static inline int dj_q(unsigned v){return (int)(v>>20);}
static inline float dj_frequency(float sweep){
    // High cut LP 20 kHz -> 40 Hz, low cut HP 20 Hz -> 14 kHz.
    return sweep<0.f?20000.f*exp2f(sweep*.0089657843f):20.f*exp2f(sweep*.0094512111f);
}
float sprout_dj_hz(int sweep){
    return sweep?dj_frequency((float)dj_clamp(sweep,-DJRange,DJRange)):0.f;
}
float sprout_dj_q(int q){return .5f*exp2f(dj_clamp(q,0,100)/30.f);}

typedef struct {float z1,z2;} DJPole;
typedef struct {
    FXRamp amount;
    DJPole lane[2];
    float g,a1,a2,a3,k,wet,trim;
} DJCut;
typedef struct {
    DJCut hp,lp;
    FXRamp q;
    float trim;
} DJFilter;

// Each stereo section keeps its own TPT integrators. Clear just the section
// that reached its dry endpoint, so moving one cut never resets the other.
static inline void dj_coefficients(DJCut*f,float sweep,float resonance){
    if(!sweep){
        f->lane[0]=f->lane[1]=(DJPole){0};
        f->wet=0;return;
    }
    float g=f->g=tanf((3.14159265359f/SR)*dj_frequency(sweep));
    float blend=fminf(1.f,fabsf(sweep)/65.f);
    f->wet=blend*blend*(3.f-2.f*blend);
    // Keep the original detent, Q law and single-cut passband trim.
    float edge=fminf(1.f,fabsf(sweep)/170.f);
    float q=.5f*exp2f((DJNeutralQ+(resonance-DJNeutralQ)*edge)/30.f);
    f->trim=1.f/(1.f+.11f*fmaxf(0.f,q-1.f));
    f->k=1.f/q;
    f->a1=1.f/(1.f+g*(g+f->k));
    f->a2=g*f->a1;
    f->a3=g*f->a2;
}
// Prevent coincident resonances from multiplying two ~11 dB peaks. For
// equal Q, minimize the cascade's squared denominator in u+1/u >= 2,
// u = tan(pi*f/SR)^2 / (gHP*gLP). Its minimum is at the geometric center
// or two off-center peaks. Near a detent, bound the higher-Q section by
// kMax/kMin times its lower-Q counterpart. Both cutoffs remain independent.
static inline float dj_overlap(const DJCut*hp,const DJCut*lp){
    if(!hp->wet || !lp->wet)return 1.f;
    float k=fmaxf(hp->k,lp->k), c=1.f-.5f*k*k;
    if(c<=0)return 1.f;
    float r=hp->g/lp->g;
    float denominator=c*(1.f+r*r)>2.f*r ?
        fabsf(1.f-r*r)*sqrtf(1.f-c*c) : (1.f-r)*(1.f-r)+r*k*k;
    float gain=3.52f*denominator*fminf(hp->k,lp->k)/(k*hp->trim*lp->trim);
    return 1.f-hp->wet*lp->wet*fmaxf(0.f,1.f-gain);
}
static inline void dj_update(DJFilter*f,int hp,int lp){
    if(hp)dj_coefficients(&f->hp,f->hp.amount.value,f->q.value);
    if(lp)dj_coefficients(&f->lp,-f->lp.amount.value,f->q.value);
    f->trim=dj_overlap(&f->hp,&f->lp);
}
static inline void dj_target(DJFilter*f,unsigned control,int bypass,int reset){
    if(reset)*f=(DJFilter){0};
    fx_target(&f->hp.amount,bypass?0:(float)dj_low(control),reset);
    fx_target(&f->lp.amount,bypass?0:(float)dj_high(control),reset);
    fx_target(&f->q,(float)dj_q(control),reset);
    if(reset)dj_update(f,1,1);
}
float sprout_dj_trim(int lowCut,int highCut,int q){
    DJFilter f;
    dj_target(&f,dj_pack(lowCut,highCut,q),0,1);
    return f.trim;
}
static inline float dj_sample(const DJCut*f,DJPole*p,float in,int hp){
    float v3=in-p->z2;
    float bp=f->a1*p->z1+f->a2*v3;
    float lp=p->z2+f->a2*p->z1+f->a3*v3;
    p->z1=2.f*bp-p->z1;
    p->z2=2.f*lp-p->z2;
    if(fabsf(p->z1)<1.e-20f)p->z1=0;
    if(fabsf(p->z2)<1.e-20f)p->z2=0;
    float out=hp?in-f->k*bp-lp:lp;
    return in+f->wet*(safe(out*f->trim)-in);
}
static inline void dj_process(DJFilter*f,float*l,float*r){
    int hp=f->hp.amount.left,lp=f->lp.amount.left,q=f->q.left;
    if(hp || lp || q){
        fx_next(&f->hp.amount);fx_next(&f->lp.amount);fx_next(&f->q);
        dj_update(f,hp || q,lp || q);
    }
    if(f->hp.wet){
        *l=dj_sample(&f->hp,f->hp.lane,*l*f->trim,1);
        *r=dj_sample(&f->hp,f->hp.lane+1,*r*f->trim,1);
    }
    if(f->lp.wet){
        *l=dj_sample(&f->lp,f->lp.lane,*l,0);
        *r=dj_sample(&f->lp,f->lp.lane+1,*r,0);
    }
}
