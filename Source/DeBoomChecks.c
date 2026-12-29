// Offline, synthetic inputs. Reuse the real ramp and effects header,
// but keep its public function distinct when linking the DSP object.
#include "Sprout.h"
#include <stdio.h>
#include <string.h>
#include <stdatomic.h>
#include <math.h>
#include <assert.h>
#define sprout_fx_default boom_check_default
#include "FXBus.h"
#undef sprout_fx_default
#define SR 48000
#include "DeBoom.h"

static float tone(float hz,int i){
    return (float)sin(6.283185307179586*hz*i/SR);
}
static double ringdown(float hz,int amount){
    DeBoom d;
    boom_target(&d,amount,1);
    double dry=0,wet=0;
    for(int i=0;i<SR/2;i++){
        float x=.3f*tone(hz,i)*expf(-4.f*i/SR),l=x,r=-.5f*x;
        boom_process(&d,&l,&r);
        assert(isfinite(l) && isfinite(r) && fabsf(l)<.4f);
        assert(fabsf(r+.5f*l)<.000001f);
        if(i<SR*.035 || !amount)assert(l==x && r==-.5f*x);
        if(i>=SR*.14 && i<SR*.32){dry+=x*x;wet+=l*l;}
    }
    return 10*log10(wet/dry);
}
static void repeat(void){
    DeBoom d;
    boom_target(&d,100,1);
    double early=0,first=0,late=0,tail=0;
    for(int i=0;i<SR/2;i++){
        int j=i%(SR/4);
        float x=.36f*expf(-12.f*j/SR)*tone(68,j)+.17f*expf(-440.f*j/SR)*tone(2600,j);
        float l=x,r=0;
        boom_process(&d,&l,&r);
        assert(!r && isfinite(l));
        if(i<SR/4)continue;
        if(j<SR*.03){first+=x*x;early+=l*l;}
        if(j>SR*.12){tail+=x*x;late+=l*l;}
    }
    printf("Second attack %.2f dB, second tail %.2f dB\n",10*log10(early/first),10*log10(late/tail));
    assert(early>.91*first && late<.18*tail);
}
static void mixed(void){
    DeBoom d;
    boom_target(&d,100,1);
    double bass=0,mid=0,top=0;
    for(int i=0;i<SR;i++){
        float l=.21f*tone(60,i)+.08f*tone(800,i)+.05f*tone(6400,i),r=-l;
        boom_process(&d,&l,&r);
        assert(l==-r);
        if(i<SR/2)continue;
        bass+=l*tone(60,i);mid+=l*tone(800,i);top+=l*tone(6400,i);
    }
    bass*=4./SR/.21;mid*=4./SR/.08;top*=4./SR/.05;
    printf("Mixed input, relative amplitude: fundamental %.4f, mids %.4f, highs %.4f\n",bass,mid,top);
    assert(bass<.36 && mid>.985 && top>.999);
}
static void bypass(void){
    DeBoom d;
    boom_target(&d,0,1);
    for(int i=0;i<SR*2;i++){
        if(i && i<SR && i%317==0)boom_target(&d,(i/317)%2?121:-5,0);
        if(i==SR)boom_target(&d,100,0);
        if(i==SR+SR/2)boom_target(&d,0,0);
        float x=.45f*tone(86,i),l=x,r=.1f;
        boom_process(&d,&l,&r);
        assert(isfinite(l) && isfinite(r) && fabsf(l)<1 && fabsf(r)<1);
        if(i<317 || i>=SR+SR/2+480)assert(l==x && r==.1f);
    }
    boom_target(&d,100,0);
    for(int i=0;i<SR;i++){
        float l=0,r=0;
        boom_process(&d,&l,&r);assert(!l && !r);
    }
}
int main(void){
    setbuf(stdout,NULL);
    (void)fx_eq;(void)fx_controls;
    int freq[]={41,63,90,120,150,300,900,5000};
    for(int k=0;k<8;k++){
        double db=ringdown(freq[k],100);
        printf("%d Hz tail %.2f dB\n",freq[k],db);
        assert(k<5?db<-8:fabs(db)<.05);
    }
    double a=ringdown(68,0),b=ringdown(68,35),c=ringdown(68,70),e=ringdown(68,100);
    assert(!a && a>b && b>c && c>e);
    repeat();mixed();bypass();
    puts("PASS: transient protection, adaptive low ringing, anti-phase stereo link, ramps and exact bypass");
}
