// Public API probes. One channel changes a single two-note figure;
// the other answers only after intervening bars of identical audio.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Step=3000, Bar=16, Frames=Step*Bar };
static float left[Frames],right[Frames];
static DSP*kit(int hand,int gap,int n,int bass){
    DSP*d=sprout_new();assert(d);
    float note[Step],rest[Step]={0};
    for(int i=0;i<n;i++){
        float level=gap?(i==5?.30f:i==5+gap?.27f:i%Bar==0 && i>=Bar?.28f:0):
                    i%Bar==0?.26f:.075f;
        if(n==2*Bar && (i==2 || i==5))level=.24f;
        float hz=bass && !(i%Bar)?78:1700;
        for(int j=0;j<Step;j++)
            note[j]=j<1600?level*expf(-.0025f*j)*sinf(6.2831853f*hz*j/48000.f):0;
        assert(sprout_add(d,hand?rest:note,hand?note:rest,Step,48000,0));
    }
    sprout_set(d,0,2400);sprout_set(d,5,100);
    sprout_set(d,1,100);sprout_set(d,2,0);sprout_set(d,3,0);
    sprout_set(d,12,n);sprout_set(d,31,Bar);
    sprout_prepare(d);
    return d;
}
static float peak(float*src){
    float p=0;
    for(int i=110;i<1400;i++)p=fmaxf(p,fabsf(src[i]));
    return p;
}
static void quote(void){
    // A single 19-bar recording never wraps back to the first call.
    DSP*answer=kit(0,0,Bar,0),*caller[]={kit(1,1,19*Bar,0),kit(1,3,19*Bar,0)};
    float base[Bar];
    sprout_set(answer,3,100);sprout_set(answer,1,58);sprout_set(answer,2,55);
    for(int target=8;target<=18;target+=target==16?2:4){
        int changes=0;
        for(int trial=1;trial<=2;trial++)for(int pass=0;pass<2;pass++){
            DSP*a=trial==1?caller[pass]:answer,*b=trial==1?answer:caller[pass];
            sprout_pair(a,b);
            sprout_set(answer,6,1);sprout_set(answer,8,trial*17891);
            sprout_reset(a);
            for(int j=0;j<=target;j++){
                if(j==target-1)sprout_set(answer,6,0);
                sprout_run(a,Frames,left,right);
            }
            for(int i=0;i<Bar;i++){
                float p=peak(left+i*Step);
                if(!pass)base[i]=p;
                else if(!i)assert(fabsf(base[i]-p)<.00001f);
                else changes+=fabsf(base[i]-p)>.001f;
            }
            sprout_pair(a,NULL);
        }
        printf("After %d bars: %d changed answer strokes\n",target,changes);
        assert(target>16?changes==0:changes>0);
    }
    sprout_free(answer);sprout_free(caller[0]);sprout_free(caller[1]);
}
static void space(void){
    DSP*a=kit(0,0,Bar,1),*b=kit(1,0,Bar,1);
    sprout_pair(a,b);
    sprout_set(b,3,100);sprout_set(b,8,91833);
    sprout_reset(a);
    sprout_run(a,Frames,left,right);float p=peak(right),q=peak(left);
    sprout_run(a,Frames,left,right);
    float yield=peak(right);
    assert(peak(left)==q && yield>p*.48f && yield<p*.80f);
    uint64_t turn=sprout_performance(b);
    sprout_set(b,6,1);
    sprout_run(a,Frames,left,right);
    assert(sprout_performance(b)==turn && peak(right)==yield);
    sprout_set(b,3,0);
    sprout_run(a,Frames,left,right);assert(peak(right)==p);
    sprout_set(b,6,0);sprout_set(b,3,100);sprout_set(b,8,91833);
    sprout_deck_ticks(b,24);sprout_reset(a);
    // A 4/4 at 1× meets B 4/4 at 1.25× every four master bars.
    for(int i=0;i<5;i++)sprout_run(a,Frames,left,right);
    SproutCursor before,after;
    assert(sprout_cursor(b,4*Frames-1,&before));
    assert(sprout_cursor(b,4*Frames,&after));
    assert(((before.seed>>44)&3u)==2 && ((after.seed>>44)&3u)==3);
    assert(after.pulse==0 && after.clip==0);
    printf("PASS: kick handoff %.3f -> %.3f, Q/zero, 1.25× approach and landing\n",p,yield);
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
}
// The oldest theme becomes eligible just as two two-bar loops
// return home. Q must still see the exact last audible fourth turn.
static void return_home(void){
    DSP*a=kit(0,0,2*Bar,1),*b=kit(1,0,2*Bar,1);
    sprout_pair(a,b);
    DSP*lane[2]={a,b};unsigned initial[2]={80781,99127};
    for(int k=0;k<2;k++){
        sprout_set(lane[k],2,60);sprout_set(lane[k],3,50);
        sprout_set(lane[k],8,initial[k]);
    }
    sprout_reset(a);
    for(int j=0;j<8;j++)sprout_run(a,Frames,left,right);
    sprout_run(a,768,left,right);
    for(int k=0;k<2;k++){
        SproutCursor before,after;
        assert(sprout_cursor(lane[k],8*Frames-1,&before));
        assert(sprout_cursor(lane[k],8*Frames,&after));
        assert(before.turn==4 && after.turn==1);
        assert(sprout_performance(lane[k])==initial[k] && after.seed==initial[k]);
        assert((before.seed==initial[k])==(k==1));
        sprout_set(lane[k],6,1);
        sprout_set_performance(lane[k],before.seed);
    }
    sprout_run(a,Frames,left,right);
    assert(sprout_performance(a)!=initial[0] && sprout_performance(b)==initial[1]);
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    puts("PASS: two-bar A/B returns to both exact seeds, Q retains the previous audible turn");
}
// Unlike a single stored shape, a multi-bar part decides the actual
// bass handoff again on every shared attack. Both choices remain possible.
static void long_kicks(void){
    DSP*a=kit(0,0,4*Bar,1),*b=kit(1,0,2*Bar,1);
    sprout_pair(a,b);
    sprout_reset(a);sprout_run(a,Frames,left,right);
    float plainA=peak(left),plainB=peak(right);
    for(int who=0;who<2;who++){
        sprout_set(a,3,who?100:0);sprout_set(b,3,who?0:100);
        sprout_reset(a);sprout_run(a,Frames,left,right);
        float partA=peak(left)/plainA,partB=peak(right)/plainB;
        assert(fabsf((who?partB:partA)-1.f)<.001f);
        float support=who?partA:partB;
        assert(support>.54f && support<.9f);
    }
    sprout_track_gain(b,0);
    sprout_reset(a);sprout_run(a,Frames,left,right);
    assert(fabsf(peak(left)-plainA)<.001f && peak(right)==0);
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    puts("PASS: independent 4-bar and 2-bar kick roles, muted partner leaves solo intact");
}
int main(void){
    setbuf(stdout,NULL);return_home();space();quote();long_kicks();
    puts("PASS: 8–16 bar recall bounded in actual measures; no borrowed downbeat");
}
