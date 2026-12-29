#pragma once
// A catalogue-only, complementary mid/side shelf. Analysis is done once
// before a pool is published. Its frequency, width and gain never chase hits.
typedef struct {
    int band;
    float coeff,midBoost,sideCut,midState,sideState,mix;
} Focus;
static inline float focus_low(float x,float c,float*state){
    float y=c*x+*state;
    *state=c*x+(1.f-2.f*c)*y;
    return y;
}
static Focus focus_profile(const float*l,const float*r,int n,double sr){
    if(!l || !r || l==r || n<4800 || sr!=48000)return (Focus){0};
    double power=0,cross=0;
    for(int i=0;i<n;i++){
        double a=l[i],b=r[i];
        power+=a*a+b*b;cross+=a*b;
    }
    // Decorrelated ambience, hard panning and silence alone do not qualify.
    if(power<1.e-8*n || !(2*cross<-.02*power))return (Focus){0};
    for(int band=1;band<=2;band++){
        double g=tan(3.141592653589793*(band==1?170.:2500.)/sr);
        float c=g/(1.+g),m=0,s=0;
        double mid=0,side=0;
        for(int i=0;i<n;i++){
            float a=.5f*(l[i]+r[i]),b=.5f*(l[i]-r[i]);
            float x=focus_low(a,c,&m),y=focus_low(b,c,&s);
            if(band==2){x=a-x;y=b-y;}
            mid+=(double)x*x;side+=(double)y*y;
        }
        double energy=mid+side;
        if(2*energy<(band==1?.12:.35)*power || side-mid<.10*energy)continue;
        // A near-null mid has no reliable centre to recover. Do not amplify
        // it or silence the only remaining signal by discarding the sides.
        if(mid<.13*energy)continue;
        // For a bilinear one-pole, Re(H)=|H|^2. Balance the expected loss
        // of side energy only in this band. Never add more than 2.8 dB.
        float width=band==1?.62f:.74f;
        double recovery=(1-width*width)*side/mid;
        if(recovery>1.38*1.38-1){
            recovery=1.38*1.38-1;
            width=sqrt(1-recovery*mid/side);
        }
        float boost=sqrt(1+recovery);
        return (Focus){.band=band,.coeff=c,.midBoost=boost-1,.sideCut=1-width,.mix=1};
    }
    return (Focus){0};
}
static inline void focus_process(Focus*f,int enabled,float*l,float*r){
    float m=.5f*(*l+*r),s=.5f*(*l-*r);
    float a=focus_low(m,f->coeff,&f->midState);
    float b=focus_low(s,f->coeff,&f->sideState);
    if(f->band==2){a=m-a;b=s-b;}
    // Keep the filters warm in bypass. Fade over 5 ms on a live change.
    if(enabled)f->mix=fminf(1,f->mix+1.f/240);
    else f->mix=fmaxf(0,f->mix-1.f/240);
    if(f->mix==0)return;
    a*=f->midBoost*f->mix;b*=f->sideCut*f->mix;
    *l+=a-b;*r+=a+b;
}
