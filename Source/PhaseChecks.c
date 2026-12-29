// Offline tests. No device, external material or audio writes.
#include <stdio.h>
#include <math.h>
#include <assert.h>
#include "Focus.h"
#include "GridReader.h"
#include "Stretch.h"

enum { n=48000 };
static float l[n],r[n];
static void check_band(int band,double hz){
    double mid0=0,mid1=0,in=0,out=0;
    for(int i=0;i<n;i++){
        double phase=6.283185307179586*hz*i/n;
        float m=.1*sin(phase),s=.135*cos(phase);
        l[i]=m+s;r[i]=m-s;
    }
    Focus f=focus_profile(l,r,n,n);
    assert(f.band==band);
    Focus mirror=focus_profile(r,l,n,n);
    assert(mirror.band==band);
    for(int i=0;i<n;i++){
        float a=l[i],b=r[i],x=r[i],y=l[i];
        focus_process(&f,1,&a,&b);
        focus_process(&mirror,1,&x,&y);
        assert(fabsf(x-b)<1e-6 && fabsf(y-a)<1e-6);
        if(i<2048)continue;
        in+=l[i]*l[i]+r[i]*r[i];out+=a*a+b*b;
        mid0+=(l[i]+r[i])*(l[i]+r[i]);mid1+=(a+b)*(a+b);
    }
    assert(fabs(10*log10(out/in))<.15 && 10*log10(mid1/mid0)>1.);
    for(int i=0;i<512;i++){
        float a=l[i],b=r[i];
        focus_process(&f,0,&a,&b);
        if(i>=241)assert(a==l[i] && b==r[i]);
    }
    assert(!focus_profile(l,l,n,n).band);
    for(int i=0;i<n;i++)r[i]=-l[i];
    assert(!focus_profile(l,r,n,n).band);
}
static void check_join(int span,int rev){
    // 120 -> 125 or 115.3846 BPM at 100 Hz means an exact half-cycle shift.
    const int frames=6000;
    for(int i=0;i<frames;i++)l[i]=sinf(i*6.283185307179586/480.);
    Warp w={0};
    warp_begin(&w,frames,span,1,NULL);
    assert(w.active);
    int compact=0;
    double power=0;
    float previous=0;
    for(int i=0;i<span;i++){
        float a=0,b=0;
        warp_read(&w,l,l,frames,span,i,rev,1,&a,&b);
        assert(isfinite(a) && a==b);
        if(i>0)assert(fabsf(a-previous)<.045);
        if(i<1024)assert(a==l[rev?frames-1-i:i]);
        if(i>=span-256)assert(a==l[rev?span-1-i:frames-span+i]);
        if(w.fadeLength<w.fade)compact=1;
        power+=a*a;previous=a;
    }
    assert(compact && fabs(power/(span*.5)-1)<.01);
    assert(fabs(w.pos-frames)<1.e-7);
}
static void check_grid(void){
    pthread_once(&gridOnce,grid_init);
    assert(grid_near(6586,6588,1) && grid_near(7084,7087,1));
    assert(!grid_near(6000,5760,1) && !grid_near(6000,6000,1.0058));
    double angle=6.283185307179586*11000/48000;
    for(int i=0;i<6003;i++){l[i]=sin(i*angle);r[i]=-.5f*l[i];}
    double error=0,power=0;
    for(int age=10;age<5990;age++){
        double t=age*6003./6000.;
        float a=0,b=0;
        grid_read(l,r,(int)t,t-(int)t,1,&a,&b);
        assert(b==-.5f*a && isfinite(a));
        double e=a-sin(angle*t);
        error+=e*e;power+=a*a;
    }
    assert(10*log10(error/power)<-56.);
    printf("PASS: 11 kHz fractional-grid error %.2f dB, no interchannel drift\n",10*log10(error/power));
}
int main(void){
    check_grid();
    assert(!focus_profile(l,r,n,n).band);
    check_band(1,80);check_band(2,8000);
    AttackMap map=analyze_attacks(l,r,6000,1);
    Warp w={0};warp_begin(&w,6000,6000,1,&map);assert(!w.active);
    for(int rev=0;rev<2;rev++){check_join(5760,rev);check_join(6240,rev);}
    puts("PASS: stereo focus, gain, bypass, silence, polarity, fixed anchors and anti-phase splices");
}
