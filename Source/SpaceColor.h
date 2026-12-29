#pragma once
// Color is local to one D return. No colored return feeds the tank or
// the detector that opens the gate.
typedef struct {
    float mix,previous[2],pickup[2],real[4],imag[4],phase[2];
} DColor;
static inline void d_amount(DColor*c,int amount,int live){
    float goal=amount*.01f;
    if(!amount && c->mix==0)return;
    c->mix=live?c->mix+.004f*(goal-c->mix):goal;
    if(fabsf(goal-c->mix)<1e-6f){
        if(!amount)*c=(DColor){0};
        else c->mix=goal;
    }
}
// First-order antiderivative anti-aliasing for a cubic soft clip.
static inline float d_primitive(float x){
    float a=fabsf(x);
    if(a>=1.f)return a-.375f;
    float u=x*x;
    return u*(.75f-.125f*u);
}
static inline float d_drive(float*previous,float input,float drive){
    float x=input*drive,y=*previous*drive;
    *previous=input;
    if(fabsf(x-y)>.001f)return (d_primitive(x)-d_primitive(y))/(x-y);
    float z=fminf(1.f,fmaxf(-1.f,.5f*(x+y)));
    return z*(1.5f-.5f*z*z);
}
static inline float d_wave(float*phase,float hz){
    float p=*phase+hz*(1.f/48000.f);
    *phase=p>=1.f?p-1.f:p;
    return sinf(*phase*6.283185307f);
}
// Damped complex modes. At 48 kHz the pole is exp((-ln(1000)/T60 +
// 2*pi*i*f)/48000). Constant-energy excitation keeps short modes punchy.
typedef struct {float re,im,weight;} DMode;
static const DMode dModes[3][4]={
    { // 196/294 Hz open fifth and its octave, 0.50–0.71 s
        {.999468289f,.025648326f,.020132127f},{.999041700f,.038466623f,.020880627f},
        {.998436027f,.051277441f,.022273834f},{.996752417f,.076870917f,.023989177f}
    },{ // Small enclosure, 312, 527, 753, 1133 Hz
        {.997948305f,.040779587f,.049357945f},{.996062222f,.068821699f,.055889388f},
        {.993238482f,.098219295f,.061889316f},{.986612849f,.147406268f,.069760149f}
    },{ // Inharmonic spring pickup, 671, 1049, 1628, 2156 Hz
        {.995650889f,.087677282f,.031496051f},{.989953883f,.136795152f,.035754665f},
        {.976505746f,.211306422f,.042262564f},{.959343288f,.278170364f,.047767181f}
    }
};
static inline void d_modes(DColor*c,int bank,float x,float*left,float*right){
    const DMode*p=dModes[bank];
    for(int i=0;i<4;i++){
        float re=c->real[i],im=c->imag[i];
        c->real[i]=re*p[i].re-im*p[i].im+x*p[i].weight;
        c->imag[i]=im*p[i].re+re*p[i].im;
    }
    float a=c->imag[0]-.8f*c->imag[3],b=c->imag[1]+.9f*c->imag[2];
    *left=a+.38f*b;*right=b+.38f*a;
}
// Keep the original opening curve. Short throws acquire grit and long
// holds open further into the sides.
static inline void d_bloom(DColor*c,float width,float*l,float*r){
    float m=c->mix;
    if(m<=0)return;
    float mid=(*l+*r)*.5f,side=(*l-*r)*(.63f+.26f*width);
    float drive=4.5f+8.f*m;
    float trim=.108f-.019f*width;
    float gl=trim*d_drive(c->previous,mid+side,drive);
    float gr=trim*d_drive(c->previous+1,mid-side,drive);
    *l+=m*(gl-.92f*(*l));
    *r+=m*(gr-.92f*(*r));
}

// Keep two small processors only for the transition. The delay history
// belongs to the space so that changing color never empties its tail.
enum { DColorFade=288 };
typedef struct {
    DColor active,old;
    int type,previous,remaining;
    unsigned cursor,valid;
} DColorRack;
typedef float DColorHistory[2][4096];
static inline void d_select(DColorRack*s,int type,int amount,int live){
    if(s->type!=type && !s->remaining){
        s->previous=s->type;
        s->old=s->active;
        s->remaining=live && s->old.mix>0 ? DColorFade:0;
        s->type=type;
        s->active=(DColor){.mix=s->old.mix};
    }
    d_amount(&s->active,amount,live);
}
static inline float d_old_weight(const DColorRack*s){
    float t=s->remaining*(1.f/DColorFade);
    return t*t*(3.f-2.f*t);
}
