#pragma once
#include <pthread.h>
// The transport stores tenths of a BPM. A recorded loop in between two
// settings can miss the next grid boundary by a couple of samples. A
// second reader at that spacing creates a moving comb filter on hats.
// Use one fractional read for the tiny rate difference (plus the rounding
// of both endpoints). Only the neutral 48 kHz path qualifies.
static inline int grid_near(int n,int span,double rate){
    if(rate!=1 || span<3000 || span>18001)return 0;
    double tolerance=2.01+.0501*(double)span*span/720000.;
    return fabs((double)n-span)<=tolerance;
}
// A fixed 64 KiB table, initialized at pool creation, never in the callback.
// Use the same windowed sinc for left and right, and never reach across a cut.
enum { GridPhases=1024, GridTaps=16 };
static float gridKernel[GridPhases+1][GridTaps];
static pthread_once_t gridOnce=PTHREAD_ONCE_INIT;
static void grid_init(void){
    const double pi=3.141592653589793;
    for(int phase=0;phase<=GridPhases;phase++){
        double sum=0;
        for(int k=0;k<GridTaps;k++){
            double x=pi*(k-7-(double)phase/GridPhases);
            double window=.42+.5*cos(x/8)+.08*cos(x/4);
            double v=x==0?1:window*sin(x)/x;
            sum+=v;
            gridKernel[phase][k]=(float)v;
        }
        for(int k=0;k<GridTaps;k++)gridKernel[phase][k]/=sum;
    }
}
static inline void grid_read(const float*l,const float*r,int i,float frac,float gain,float*a,float*b){
    const float*h=gridKernel[(int)(frac*GridPhases+.5f)];
    float x=0,y=0;
    for(int k=0;k<GridTaps;k++){
        x+=l[i+k-7]*h[k];y+=r[i+k-7]*h[k];
    }
    *a+=gain*x;*b+=gain*y;
}
