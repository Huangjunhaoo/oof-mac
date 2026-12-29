// Left carries a drum decay across a slice edge. Right marks a later
// unwanted hit in that decay and the chosen replacement attack. Moving
// the marker onto the seam must remove only the left-channel extension.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
enum { step=6000, total=step*16 };
static float l[total],r[total],a[total],b[total];
static DSP* source(int spike,int bass){
    DSP*d=sprout_new();assert(d);
    memset(l,0,sizeof l);memset(r,0,sizeof r);
    for(int j=0;j<2*step;j++)
        l[j]=.22f*cos(6.283185307179586*j/(bass?480.:96.))*exp(-j/14500.);
    r[step+spike]=.72f;
    for(int j=2*step;j<total;j++){
        int k=j%step;
        r[j]=bass?.28f*cos(6.283185307179586*k/480.)*exp(-k/3400.):k<180?.4f*(1-k/180.f):0;
    }
    for(int i=0;i<16;i++)assert(sprout_add(d,l+i*step,r+i*step,step,48000,0));
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,2,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,8,731);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);sprout_reset(d);
    return d;
}
static void render(DSP*d,int length,int block){
    for(int at=0;at<length;at+=block){
        int n=length-at<block?length-at:block;
        sprout_run(d,n,a+at,b+at);
    }
}
static double rms(const float*x,int start,int count){
    double energy=0;
    for(int i=start;i<start+count;i++)energy+=x[i]*x[i];
    return sqrt(energy/count);
}

static void probe(int bpm,int pitch,int human){
    int span=720000/bpm;
    float attack[18000],ref[18000];
    for(int decay=0;decay<=1;decay++){
        DSP*d=source(decay?2100:0,0);
        sprout_set(d,0,bpm*10);sprout_set(d,39,pitch);sprout_set(d,4,human);
        sprout_reset(d);render(d,span*2,127);
        assert(sprout_get(d,10)>=2 && rms(b,span,400)>.045);
        if(decay){
            assert(rms(a,span+500,350)>.02);
            assert(rms(a,span+span/2,span/2)==0);
            // The different marker changes the analysis of the source
            // very slightly when feel is on. No marker may leak through.
            for(int j=0;j<2*span;j++)assert(fabsf(attack[j]-b[j])<.00001f);
            memcpy(attack,b,2*span*sizeof(float));
            memcpy(ref,a,2*span*sizeof(float));
            sprout_reset(d);render(d,2*span,509);
            assert(!memcmp(ref,a,2*span*sizeof(float)));
            assert(!memcmp(attack,b,2*span*sizeof(float)));
        }else{
            assert(rms(a,span+500,350)==0);
            memcpy(attack,b,2*span*sizeof(float));
        }
        sprout_free(d);
    }
}
static void bassOverlap(void){
    for(int bass=0;bass<=1;bass++){
        DSP*d=source(4200,bass);
        render(d,step*2,257);
        assert(sprout_get(d,10)>=2 && rms(a,step+500,350)>.01);
        double late=rms(a,step+1750,200);
        assert(bass?late==0:late>.012);
        sprout_free(d);
    }
}
static void oneShot(void){
    DSP*d=sprout_new();assert(d);
    for(int j=0;j<step*4;j++)l[j]=.22f*cos(6.283185307179586*j/96.)*exp(-j/14500.);
    assert(sprout_add(d,l,l,step*4,48000,0));
    sprout_set(d,0,1200);sprout_set(d,1,0);sprout_set(d,2,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,8,731);sprout_set(d,11,1);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);sprout_reset(d);render(d,step,127);
    // Trigger just one shuffled offbeat and allow its voice to die away.
    sprout_set(d,1,100);render(d,step,127);
    sprout_set(d,1,0);render(d,3*step,127);
    assert(rms(a,step+3700,200)>.03);
    int last=3*step-1;
    while(last>0 && fabsf(a[last])<1e-8f)last--;
    assert(last>10000 && last<3*step-1 && rms(a,last-160,160)<.008);
    sprout_free(d);
}
int main(void){
    for(int p=-60;p<=60;p+=60)for(int bpm=80;bpm<=240;bpm+=40){
        probe(bpm,p,0);probe(bpm,p,100);
    }
    bassOverlap();oneShot();
    puts("PASS: natural loop and one-shot decays, clean attacks, bass overlap, tempo / pitch / feel, block invariance");
}
