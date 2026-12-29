// Each source occupies its own side of the stereo bus. At every cutoff
// the unedited lane must be bit-identical, including during fast sweeps.
#include "Sprout.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <assert.h>
#include <limits.h>
enum { Step=6000, Frames=16*Step };
static float in[Step],zero[Step],left[Frames],right[Frames],copy[2*Frames],ref[Frames];
static DSP* probe(int side){
    DSP*d=sprout_new();assert(d);
    for(int i=0;i<Step;i++){
        double phase=6.283185307179586*i/48000.;
        in[i]=.055*(sin(phase*80)+sin(phase*896)+sin(phase*6000));
    }
    for(int i=0;i<16;i++)
        assert(sprout_add(d,side?zero:in,side?in:zero,Step,48000,0));
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);sprout_set(d,6,1);
    sprout_set(d,12,16);sprout_set(d,31,16);sprout_prepare(d);
    return d;
}
static double amplitude(const float*buf,double freq){
    double a=0,b=0;
    for(int j=Frames/2;j<Frames;j++){
        double w=6.283185307179586*freq*j/48000.;
        a+=buf[j]*cos(w);b+=buf[j]*sin(w);
    }
    return hypot(a,b)*4/Frames;
}
static void render(DSP*d,int count){
    sprout_reset(d);
    for(int j=0;j<Frames;j+=count)
        sprout_run(d,Frames-j<count?Frames-j:count,left+j,right+j);
    assert(sprout_copy(d,copy,Frames)==Frames);
    for(int j=0;j<Frames;j++)assert(copy[2*j]==left[j] && copy[2*j+1]==right[j]);
}
static void sweep(DSP*d,int block){
    memset(left,0,sizeof left);memset(right,0,sizeof right);
    sprout_dj_set(d,0,15);sprout_reset(d);
    for(int j=0;j<Frames;){
        sprout_dj_set(d,(j/997)%3==0?-1000:(j/997)%3==1?1000:0,100);
        int end=j+997>Frames?Frames:j+997;
        while(j<end){
            int n=end-j<block?end-j:block;
            sprout_run(d,n,left+j,right+j);j+=n;
        }
    }
    for(int j=0;j<Frames;j++)assert(isfinite(left[j]) && fabsf(left[j])<.991f && right[j]==ref[j]);
}
static void dual_sweep(DSP*d,int block,const float*other){
    // Retarget both filters before the previous 480-frame ramps finish.
    static const int moves[][3]={
        {0,0,15},{1000,1000,100},{580,500,100},{580,0,100},
        {580,500,0},{0,500,0},{1000,93,100},{120,940,100}
    };
    sprout_dj_dual(d,0,0,15);sprout_reset(d);
    for(int j=0;j<Frames;){
        const int*m=moves[(j/373)%(sizeof moves/sizeof *moves)];
        sprout_dj_dual(d,m[0],m[1],m[2]);
        int end=j+373>Frames?Frames:j+373;
        while(j<end){
            int n=end-j<block?end-j:block;
            sprout_run(d,n,left+j,right+j);j+=n;
        }
    }
    for(int j=0;j<Frames;j++)assert(isfinite(left[j]) && fabsf(left[j])<.991f && right[j]==other[j]);
}
static void dual(DSP*a,DSP*b){
    static float savedA[Frames],savedB[Frames];
    sprout_dj_set(a,INT_MIN,101);
    assert(!sprout_dj_low(a) && sprout_dj_high(a)==1000 && sprout_dj_sweep(a)==-1000);
    sprout_dj_dual(a,INT_MAX,-1,INT_MIN);
    assert(sprout_dj_low(a)==1000 && !sprout_dj_high(a) && !sprout_dj_resonance(a));
    assert(sprout_dj_trim(0,500,100)==1 && sprout_dj_trim(580,0,100)==1);

    // Broad pass band, ~400 Hz to 1.62 kHz. At small levels the measured
    // response must equal the product of both original sections.
    const int freq[]={80,896,6000};
    double expected[3];
    sprout_dj_set(a,457,15);sprout_dj_set(b,-404,15);render(a,101);
    for(int i=0;i<3;i++)expected[i]=amplitude(left,freq[i])*amplitude(right,freq[i])/amplitude(ref,freq[i]);
    sprout_dj_dual(a,457,404,15);sprout_dj_dual(b,0,0,15);render(a,337);
    assert(sprout_dj_low(a)==457 && sprout_dj_high(a)==404 && !sprout_dj_sweep(a));
    assert(sprout_dj_trim(457,404,15)==1 && !memcmp(right,ref,sizeof ref));
    for(int i=0;i<3;i++)assert(fabs(amplitude(left,freq[i])/expected[i]-1)<.003);
    double lo=amplitude(left,80)/amplitude(ref,80),mid=amplitude(left,896)/amplitude(ref,896);
    double hi=amplitude(left,6000)/amplitude(ref,6000);
    assert(lo<.05 && mid>.92 && hi<.08);
    memcpy(savedA,left,sizeof savedA);

    // Coincident resonances around 894 Hz on B. The extra linear trim
    // comes from the same calculation used for the static UI curve.
    sprout_dj_dual(b,580,500,100);render(a,173);
    assert(!memcmp(left,savedA,sizeof savedA));
    double peak=amplitude(right,896)/amplitude(ref,896);
    assert(peak>3.4 && peak<3.53);
    double trim=sprout_dj_trim(580,500,100);
    assert(trim>.27 && trim<.31);
    memcpy(savedB,right,sizeof savedB);
    sprout_dj_dual(a,1000,1000,100);render(a,257);
    assert(!memcmp(right,savedB,sizeof savedB));
    for(int i=0;i<3;i++)assert(amplitude(left,freq[i])<.001*amplitude(ref,freq[i]));
    printf("PASS: simultaneous low/mid/high %.1f / %.1f / %.1f dB, coincident Q peak %.1f dB, independent A/B and crossed cuts\n",
           20*log10(lo),20*log10(mid),20*log10(hi),20*log10(peak));

    sprout_dj_dual(a,457,404,15);sprout_set(a,13,1);render(a,41);
    assert(!memcmp(left,ref,sizeof ref) && !memcmp(right,ref,sizeof ref));
    sprout_set(a,13,0);render(a,491);
    assert(!memcmp(left,savedA,sizeof savedA) && !memcmp(right,savedB,sizeof savedB));
    dual_sweep(a,17,savedB);memcpy(savedA,left,sizeof savedA);dual_sweep(a,509,savedB);
    assert(!memcmp(left,savedA,sizeof savedA));

    // Disabling LP must leave the running HP history bit-exact. Then
    // switch both off and require exact dry output after one ramp.
    sprout_dj_dual(a,457,0,15);sprout_dj_set(b,457,15);sprout_reset(a);
    sprout_run(a,2048,left,right);assert(!memcmp(left,right,2048*sizeof(float)));
    sprout_dj_dual(a,457,404,15);sprout_run(a,2048,left,right);
    assert(fabsf(left[0]-right[0])<.001f && memcmp(left,right,2048*sizeof(float)));
    sprout_dj_dual(a,457,0,15);sprout_run(a,2048,left,right);
    assert(!memcmp(left+479,right+479,(2048-479)*sizeof(float)));
    sprout_dj_dual(a,580,500,100);sprout_dj_set(b,0,15);sprout_run(a,2048,left,right);
    sprout_dj_dual(a,0,0,100);sprout_run(a,2048,left,right);
    assert(!memcmp(left+479,right+479,(2048-479)*sizeof(float)));
    puts("PASS: dual filter reset, compare, 10 ms ramps, exact endpoints and callback independence");
}
int main(void){
    DSP*a=probe(0),*b=probe(1);sprout_pair(a,b);
    assert(sprout_dj_sweep(a)==0 && sprout_dj_resonance(b)==15 && !sprout_dj_hz(0));
    assert(fabs(sprout_dj_q(15)-.707107)<.0001);
    sprout_dj_set(a,1200,-4);
    assert(sprout_dj_sweep(a)==1000 && sprout_dj_resonance(a)==0);
    sprout_dj_set(a,0,100);render(a,128);
    assert(!memcmp(left,right,sizeof ref));memcpy(ref,right,sizeof ref);
    double lo=amplitude(ref,80),hi=amplitude(ref,6000);
    assert(lo>.03 && hi>.03);
    sprout_dj_set(a,-500,15);render(a,251);
    assert(!memcmp(right,ref,sizeof ref));
    double peak=amplitude(left,896),lp=amplitude(left,6000)/hi;
    assert(lp<.035 && amplitude(left,80)/lo>.98);
    sprout_dj_set(a,-500,100);render(a,397);
    double ratio=amplitude(left,896)/peak;
    assert(ratio>3 && !memcmp(right,ref,sizeof ref));
    sprout_dj_set(a,0,15);sprout_dj_set(b,500,15);render(a,512);
    double hp=amplitude(right,80)/lo;
    assert(!memcmp(left,ref,sizeof ref) && hp<.035 && amplitude(right,6000)/hi>.98);
    printf("PASS: independent DJ LP/HP stopband %.1f / %.1f dB; Q lift %.1f dB, flat center and stereo export\n",
           20*log10(lp),20*log10(hp),20*log10(ratio));
    dual(a,b);
    sprout_dj_set(a,-500,85);sprout_set(a,13,1);render(a,181);
    assert(!memcmp(left,ref,sizeof ref) && !memcmp(right,ref,sizeof ref));
    sprout_set(a,13,0);sprout_dj_set(b,0,15);
    sweep(a,97);memcpy(copy,left,sizeof ref);sweep(a,321);
    assert(!memcmp(copy,left,sizeof ref));
    sprout_dj_set(a,0,100);sprout_run(a,Frames,left,right);
    assert(!memcmp(left+480,right+480,(Frames-480)*sizeof(float)));
    sprout_dj_set(a,0,15);
    for(int i=0;i<3;i++){
        double freq=(double[]){80,896,6000}[i];
        sprout_eq_set(a,i,(int)freq,i==1 ? -60 : 60,150);
        render(a,511);
        assert(!memcmp(right,ref,sizeof ref));
        double delta=20*log10(amplitude(left,freq)/amplitude(ref,freq));
        printf("Band %d, %.0f Hz: %.2f dB\n",i,freq,delta);
        assert(fabs(delta-(i==1?-6:6))<.06);
        sprout_eq_set(a,i,(int)freq,0,100);
    }
    sprout_eq_set(a,0,120,90,30);render(a,193);
    double wide=amplitude(left,80);
    sprout_eq_set(a,0,120,90,800);render(a,197);
    assert(wide>amplitude(left,80)*1.6);
    sprout_eq_set(a,0,80,0,100);
    sprout_boom_set(a,100);render(a,139);
    assert(!memcmp(right,ref,sizeof ref) && amplitude(left,80)<.8*lo);
    sprout_boom_set(a,50);sprout_eq_set(a,1,896,-80,170);
    sprout_set(a,13,1);render(a,237);
    assert(!memcmp(left,ref,sizeof ref) && !memcmp(right,ref,sizeof ref));
    sprout_set(a,13,0);
    sweep(a,97);memcpy(copy,left,sizeof ref);sweep(a,321);
    assert(!memcmp(copy,left,sizeof ref));
    for(int j=0;j<300;j++){
        int cut=j%2?-120:120;
        for(int i=0;i<3;i++)sprout_eq_set(a,i,j%3?80:17900,cut,j%7?1000:30);
        sprout_boom_set(a,j%3?100:0);
        sprout_run(a,371,left,right);
        for(int k=0;k<371;k++)assert(isfinite(left[k]) && fabsf(left[k])<.991f);
    }
    for(int i=0;i<3;i++)sprout_eq_set(a,i,1700,0,100);
    sprout_boom_set(a,0);sprout_dj_set(a,0,15);
    sprout_run(a,Frames,left,right);
    assert(!memcmp(left+480,right+480,(Frames-480)*sizeof(float)));
    puts("PASS: parametric nodes, Q, de-boom, dry bypass and callback independence");
    sprout_dj_dual(a,250,990,100);sprout_run(a,1200,left,right);
    sprout_track_gain(a,0);sprout_run(a,1200,left,right);
    for(int i=240;i<1200;i++)assert(left[i]==0);
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
    puts("PASS: comparison, click-free ramp endpoint, rapid gestures, callback independence and mute");
}
