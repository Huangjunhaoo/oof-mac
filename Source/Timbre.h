#pragma once
#include <math.h>

// Soft descriptors, never a fixed instrument ID. A drum and a shaker can
// share one slice. Keep the proportions and compare the actual mixture.
typedef struct {float low,high,focus,position,confidence;} Timbre;

// Two-pole Butterworth outputs have complementary power responses.
// Split the upper output again to get bass, body and high percussion.
typedef struct {double band,low;} TimbreState;
typedef struct {double g,scale;} TimbreSplit;
static inline TimbreSplit timbre_split(double cutoff,double sr){
    double g=tan(3.141592653589793*fmin(.40,cutoff/sr));
    return (TimbreSplit){g,1./(1.+g*(1.4142135623730951+g))};
}
static inline double timbre_high(TimbreState*s,TimbreSplit f,double x,double*low){
    double h=(x-(1.4142135623730951+f.g)*s->band-s->low)*f.scale;
    double b=s->band+f.g*h;
    *low=s->low+f.g*b;
    s->band=b+f.g*h;
    s->low=*low+f.g*b;
    return h;
}

// Loader only. Sum channel energies, never samples, to retain wide or
// polarity-inverted hits. Twelve windows describe how tightly the energy
// clusters in time and whether the stroke arrives early or late.
static Timbre timbre_measure(const float*l,const float*r,int len,double rate){
    enum { Windows=12 };
    double sr=48000.*rate;
    if(!l || !r || len<Windows || !isfinite(sr) || sr<1000.)return (Timbre){0};
    int n=(int)fmin(len,fmin(73728.,.096*sr+.5));
    TimbreSplit bass=timbre_split(200.,sr),air=timbre_split(2600.,sr);
    double low=0,body=0,high=0,energy[Windows]={0};
    for(int ch=0;ch<2;ch++){
        const float*x=ch?r:l;
        TimbreState a={0},b={0};
        int i=0;
        for(int w=0;w<Windows;w++){
            int end=n*(w+1)/Windows;
            double e=0;
            for(;i<end;i++){
                double z=x[i],lo,mid;
                double upper=timbre_high(&a,bass,z,&lo);
                double hi=timbre_high(&b,air,upper,&mid);
                low+=lo*lo;body+=mid*mid;high+=hi*hi;
                e+=z*z;
            }
            energy[w]+=e;
        }
    }
    double total=low+body+high,sum=0,squares=0,moment=0;
    for(int w=0;w<Windows;w++){
        sum+=energy[w];squares+=energy[w]*energy[w];moment+=energy[w]*w;
    }
    if(!(total>0.) || !(sum>0.) || !isfinite(total+sum))return (Timbre){0};
    // Effective occupied windows via inverse participation. Quiet and
    // very short fragments carry less evidence, especially below 200 Hz.
    double focus=(Windows-sum*sum/squares)/(Windows-1);
    double trust=sum/(sum+2.e-6*n)*fmin(1.,n/(.024*sr));
    return (Timbre){low/total,high/total,fmax(0.,focus),moment/(sum*(Windows-1)),trust};
}

// Half the L1 distance across all three bands, plus envelope shape.
// reorder() fades this cost along with its other preferences at high shuffle.
static inline float timbre_distance(Timbre a,Timbre b){
    float lo=a.low-b.low,hi=a.high-b.high;
    float bands=.5f*(fabsf(lo)+fabsf(hi)+fabsf(lo+hi));
    float shape=.14f*fabsf(a.focus-b.focus)+.20f*fabsf(a.position-b.position);
    return fminf(a.confidence,b.confidence)*(.76f*bands+shape);
}
