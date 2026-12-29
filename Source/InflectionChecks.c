// Verify actual PCM with neutral density, shuffle and timing. Identical
// hits make a mere source permutation inaudible, even to the test.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Step=3000, N=16, Count=Step*N };
static float l[Count],r[Count],save[Count];
static DSP* make(int lead){
    DSP*d=sprout_new();assert(d);
    float pulse[Step]={0},zero[Step]={0};
    for(int i=0;i<N;i++){
        float level=!lead || i%4==lead || !(i%4)?.24f:0.f;
        for(int j=0;j<700;j++)
            pulse[j]=level*expf(-.004f*j)*sinf(.17f*j);
        assert(sprout_add(d,lead?zero:pulse,lead?pulse:zero,Step,48000,0));
    }
    sprout_set(d,0,2400);sprout_set(d,5,100);
    sprout_set(d,1,100);sprout_set(d,12,N);sprout_set(d,31,N);
    sprout_prepare(d);
    return d;
}
static float peak(int start){
    float value=0;
    for(int j=start+104;j<start+600;j++)value=fmaxf(value,fabsf(l[j]));
    return value;
}
static void run(DSP*d,int block){
    for(int j=0;j<Count;j+=block)
        sprout_run(d,Count-j<block?Count-j:block,l+j,r+j);
}
static int motion(DSP*d,int amount){
    sprout_set(d,8,91833);sprout_set(d,3,amount);
    sprout_set(d,6,0);sprout_reset(d);
    int changed=0,rolls=0;
    float prior[N];
    for(int lap=0;lap<8;lap++){
        run(d,257);
        for(int i=0;i<N;i++){
            float a=peak(i*Step),b=peak(i*Step+Step/2);
            assert(a>0 && a<.21f);
            if(!i && lap)assert(a==prior[0] && !b);
            if(b>.012f){assert(i==7 || i==15);rolls++;}
            if(lap && (a>2*prior[i] || prior[i]>2*a))changed++;
            prior[i]=a;
            SproutCursor c;assert(sprout_cursor(d,(lap*N+i)*Step,&c));
            assert(c.turn==(amount?1+lap%4:0));
        }
    }
    if(!amount)assert(!rolls && !changed);
    if(amount==100){
        assert(rolls && changed>20);
        uint64_t selected=sprout_performance(d);
        assert(selected>>32);
        memcpy(save,l,sizeof l);
        sprout_set(d,6,1);
        run(d,503);
        assert(!memcmp(save,l,sizeof l));
        sprout_set(d,8,123);
        sprout_set_performance(d,selected);
        sprout_reset(d);run(d,111);
        // An absolute start has no outgoing reader to crossfade for 88
        // frames. The next wrap must match down to its very first sample.
        assert(!memcmp(save+88,l+88,sizeof l-88*sizeof(float)));
        run(d,237);
        assert(!memcmp(save,l,sizeof l));
        sprout_set(d,1,0);sprout_reset(d);run(d,131);
        for(int j=0;j<Count;j++)assert(!l[j] && !r[j]);
        sprout_set(d,1,100);sprout_set(d,3,0);sprout_reset(d);run(d,133);
        for(int i=0;i<N;i++)assert(peak(i*Step)==peak(0) && !peak(i*Step+Step/2));
    }
    printf("Depth %d: %d strong level changes, %d measured doubles\n",amount,changed,rolls);
    return changed;
}
static void exchange(DSP*d){
    // Only move the other player's taps. Neither lane uses shuffle.
    float gap=0,collision=0;
    for(int lead=1;lead<=3;lead+=2){
        DSP*caller=make(lead);
        sprout_pair(caller,d);
        sprout_set(d,8,91833);sprout_set(d,6,0);sprout_set(d,3,100);
        sprout_reset(caller);
        for(int lap=0;lap<6;lap++){
            run(caller,181);
            if(!lap)continue;
            for(int j=0;j<N;j+=4){
                gap+=peak((j+4-lead)*Step);collision+=peak((j+lead)*Step);
            }
        }
        sprout_pair(caller,NULL);sprout_free(caller);
    }
    assert(gap>1.5f*collision);
    printf("PASS: full-density, zero-shuffle response, summed peaks in gaps %.3f vs clashes %.3f\n",gap,collision);
}
// Identical impulses remove all timbre and shuffle clues. Compare the
// rendered signal over a complete question and answer, not just the seed.
static void sweep(DSP*d){
    float previous[4*N]={0};
    unsigned kinds=0;
    for(int depth=0;depth<=100;depth++){
        sprout_set(d,6,0);sprout_set(d,8,91833);
        sprout_set(d,3,depth);sprout_reset(d);
        int changed=0;
        float first=0;
        for(int step=0;step<4*N;step++){
            sprout_run(d,Step,l,r);
            int kind=sprout_get(d,18);
            assert(kind>=0 && kind<=5);
            if(kind){
                assert(step%8==7 && depth>28);
                kinds|=1u<<kind;
            }
            float a=peak(0);
            assert(a>0 && isfinite(a));
            if(!step)first=a;
            if(!(step%N))assert(a==first && !kind);
            changed+=fabsf(previous[step]-a)>1.e-6f;
            previous[step]=a;
        }
        assert(changed>0);
    }
    // A particular four-bar statement need not use all ornaments.
    // Check the extended vocabulary over several independent takes.
    for(int take=1;take<=8;take++){
        sprout_set(d,8,70123*take);sprout_set(d,3,100);sprout_reset(d);
        for(int step=0;step<8*N;step++){
            sprout_run(d,Step,l,r);
            int kind=sprout_get(d,18);
            assert(kind>=0 && kind<=5);
            if(!kind)continue;
            assert(step%8==7);
            kinds|=1u<<kind;
            // Check the grace notes and the delayed main attack separately.
            if(kind==2)assert(peak(912)>peak(0));
            if(kind==3)assert(peak(1392)>peak(696) && peak(696)>peak(0));
            if(kind==4)assert(peak(2000)>peak(1000) && peak(1000)>peak(0));
            if(kind==5)assert(peak(1500)>peak(0));
        }
    }
    printf("Articulations in sweep: %x\n",kinds);
    assert(kinds==0x3e);
    puts("PASS: each adjacent setting changes rendered levels, five pickup types and stable downbeats");
}
int main(void){
    DSP*d=make(0);
    int fixed=motion(d,0),medium=motion(d,45),high=motion(d,100);
    assert(!fixed && medium>0 && high>medium);
    exchange(d);sweep(d);sprout_free(d);
    puts("PASS: audible evolution alone, extra attacks, anchors, mute, 100 cursor, Q and saved PCM replay");
}
