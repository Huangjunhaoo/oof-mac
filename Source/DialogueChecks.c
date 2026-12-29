// Offline public-API experiment. The caller is panned right; the player
// answering is panned left. Only the caller's PCM changes between trials.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { step=3000, bar=16, turns=4, ticks=bar*turns, frames=ticks*step };
static float l[frames],r[frames],reference[frames];
typedef struct {int hit[ticks],clip[ticks];} Part;
typedef struct {int changed,gaps,clashes;} Score;

static DSP *lane(int call){
    DSP *d=sprout_new();assert(d);
    float pulse[step],quiet[step]={0};
    for(int i=0;i<bar;i++){
        // Same four quarter-note anchors. An identical set of weaker
        // strokes is placed on either the first or last offbeat of each beat.
        float level=i%4==0?.31f:call==0?.052f:i%4==call?.19f:0;
        if(call==5 || call==6){
            // Both calls leave the first half of the bar identical.
            // Only the distance between their two closing strokes differs.
            level=i==0?.42f:i==9?.30f:i==9+(call-4)?.25f:0;
        }
        for(int j=0;j<step;j++){
            float t=j/48000.f;
            pulse[j]=j>=1500?0:level*expf(-220*t)*sinf(t*(i%4?3000.f:650.f));
        }
        assert(sprout_add(d,call?quiet:pulse,call?pulse:quiet,step,48000,0));
    }
    sprout_set(d,0,2400);sprout_set(d,5,100);
    sprout_set(d,1,call?100:50);sprout_set(d,2,call?0:55);
    sprout_set(d,12,bar);sprout_set(d,31,bar);
    sprout_prepare(d);
    return d;
}
static int hit(const float*channel,int i){
    // Measure the actual output away from the 88-frame join.
    float peak=0;
    for(int j=112;j<660;j++)peak=fmaxf(peak,fabsf(channel[i*step+j]));
    return peak>.004f;
}
static Part play(DSP*answer,DSP*caller,int pattern,int swap,int seed,int amount,int lock,int mute,int block,int loops){
    DSP*a=swap?answer:caller,*b=swap?caller:answer;
    sprout_pair(a,b);
    sprout_track_gain(caller,mute?0:100);
    sprout_set(caller,8,91763);sprout_set(answer,8,seed);
    sprout_set(caller,6,lock);sprout_set(answer,6,lock);
    sprout_set(answer,3,amount);
    sprout_reset(a);
    int n=loops*bar*step;
    for(int k=0;k<n;k+=block)sprout_run(a,n-k<block?n-k:block,l+k,r+k);
    Part p={0};
    for(int i=0;i<loops*bar;i++){
        SproutCursor c;
        assert(sprout_cursor(answer,i*step,&c));
        p.hit[i]=hit(l,i);
        p.clip[i]=c.clip;
        assert(p.hit[i]==(c.clip>=0));
        assert(hit(r,i)==(!mute && (i%4==0 || i%4==pattern)));
        if(!(i%bar))assert(c.clip==0);
    }
    sprout_pair(a,NULL);
    return p;
}

static Score exchange(DSP*answer,DSP*early,DSP*late,int swap,int amount){
    Score score={0};
    int loops=amount==100?2:4;
    for(int trial=1;trial<=8;trial++){
        int seed=trial*17891;
        Part a=play(answer,early,1,swap,seed,amount,0,0,257,loops);
        Part b=play(answer,late,3,swap,seed,amount,0,0,257,loops);
        for(int i=0;i<bar;i++)assert(a.clip[i]==b.clip[i]);
        for(int i=bar+1;i<bar*loops;i+=2){
            score.changed+=a.hit[i]!=b.hit[i];
            score.gaps+=i%4==1?b.hit[i]:a.hit[i];
            score.clashes+=i%4==1?a.hit[i]:b.hit[i];
        }
    }
    printf("%s, evolution %d: %d changed offbeats, %d answers in gaps vs %d overlapping attacks\n",
           swap?"B to A":"A to B",amount,score.changed,score.gaps,score.clashes);
    return score;
}
static void short_figure(DSP*answer){
    int matched=0,other=0;
    sprout_set(answer,3,100);
    sprout_set(answer,6,0);
    for(int gap=1;gap<=2;gap++){
        DSP*caller=lane(4+gap);
        sprout_pair(caller,answer);
        for(int trial=1;trial<=12;trial++){
            sprout_set(answer,8,trial*17891);
            sprout_reset(caller);
            sprout_run(caller,(bar+4)*step,l,r);
            for(int j=1;j<4;j++)assert(!hit(r,bar+j));
            if(hit(l,bar+1)){
                matched+=hit(l,bar+1+gap);
                other+=hit(l,bar+4-gap);
            }
        }
        sprout_pair(caller,NULL);sprout_free(caller);
    }
    assert(matched>other && matched>=8);
    printf("PASS: same opening gap, different two-hit calls: %d matching intervals vs %d opposite\n",matched,other);
}
// A two-stroke figure occurs in one measure only. All other bars
// contain identical material. Unlock immediately after the call so
// that the immediate reply cannot seed the delayed one.
static DSP *memory_call(int gap,int cue,int meter){
    DSP*d=sprout_new();assert(d);
    float pulse[step],quiet[step]={0};
    int at=cue*meter+5;
    for(int i=0;i<6*meter;i++){
        float level=i==at?.19f:i==at+gap?.13f:i%meter==0 && i/meter!=cue?.12f:0;
        for(int j=0;j<step;j++)
            pulse[j]=j>=1500?0:level*expf(-.004f*j)*sinf(.12f*j);
        assert(sprout_add(d,quiet,pulse,step,48000,0));
    }
    sprout_set(d,0,2400);sprout_set(d,5,100);
    sprout_set(d,1,100);sprout_set(d,2,0);sprout_set(d,3,0);
    sprout_set(d,12,6*meter);sprout_set(d,31,meter);
    if(meter==14){sprout_source_unit(d,2);sprout_meter(d,(1<<24)|(7<<8)|21,0);}
    sprout_prepare(d);return d;
}
static void delayed(DSP*answer,int slot,int wait,int swap,int cue,int meter){
    DSP*early=memory_call(1,cue,meter),*late=memory_call(3,cue,meter);
    int changes=0,target=cue+wait;
    // For expiry, cross-meter and single-style probes isolate just one
    // bar. In the other cases leave intervening turns free to respond.
    int unlock=slot || wait>4 || meter!=bar?target-1:cue+1;
    if(slot==JazzTrade)unlock=cue+1;
    uint64_t performance[6];
    float prev[6*bar],call[6*bar];
    for(int trial=1;trial<=4;trial++){
        for(int take=0;take<2;take++){
            DSP*caller=take?late:early,*a=swap?answer:caller,*b=swap?caller:answer;
            sprout_pair(a,b);
            sprout_set(answer,1,slot?100:50);sprout_set(answer,2,slot?0:55);
            sprout_set(answer,15,slot);sprout_set(answer,3,100);
            sprout_set(answer,8,trial*17891);sprout_set(answer,6,1);
            sprout_set(caller,8,91763);sprout_reset(a);
            for(int i=0;i<(target+1)*bar;i++){
                if(i==unlock*bar)sprout_set(answer,6,0);
                sprout_run(a,step,l,r);
                if(i<target*bar && !(i%bar)){
                    if(!take)performance[i/bar]=sprout_performance(answer);
                    else assert(performance[i/bar]==sprout_performance(answer));
                }
                float left=0,right=0;
                for(int j=112;j<step;j++){
                    left=fmaxf(left,fabsf(l[j]));right=fmaxf(right,fabsf(r[j]));
                }
                if(!take){prev[i]=left;call[i]=right;}
                else{
                    if(i/meter!=cue)assert(fabsf(call[i]-right)<.00001f);
                    if(i==cue*meter+6)assert(call[i]>.01f && right<.001f);
                    float delta=fabsf(left-prev[i]);
                    if(i<=target*bar)assert(delta<.00001f);
                    else changes+=delta>.001f;
                }
            }
            sprout_pair(a,NULL);
        }
    }
    printf("%s, profile %d, %d-step caller: %d audible changes after %d bars\n",
           swap?"B to A":"A to B",slot,meter,changes,wait);
    assert(wait>4?changes==0:changes>0);
    sprout_free(early);sprout_free(late);
}
static void long_memory(DSP*answer){
    delayed(answer,0,2,0,0,bar);
    delayed(answer,0,3,1,2,bar);
    delayed(answer,0,4,0,1,bar);
    delayed(answer,0,5,1,0,bar);
    delayed(answer,0,4,0,0,14);
    for(int slot=JazzSwing;slot<=JazzAlice;slot++)delayed(answer,slot,4,0,0,bar);
    puts("PASS: distinct figures two to four bars ago, identical intervening audio, downbeat and expiry");
}
int main(void){
    setbuf(stdout,NULL);
    DSP*answer=lane(0),*early=lane(1),*late=lane(3);
    int passed=1;
    for(int swap=0;swap<=1;swap++){
        for(int lock=0;lock<=1;lock++){
            Part a=play(answer,early,1,swap,75311,100,lock,!lock,223,2);
            Part b=play(answer,late,3,swap,75311,100,lock,!lock,223,2);
            for(int i=0;i<bar*2;i++){
                assert(a.clip[i]==b.clip[i]);
                if(lock)assert(a.clip[i]==a.clip[i%bar]);
            }
        }
        play(answer,early,1,swap,14711,100,0,0,127,4);
        memcpy(reference,l,sizeof l);
        play(answer,early,1,swap,14711,100,0,0,509,4);
        assert(!memcmp(reference,l,sizeof l));
        Score a=exchange(answer,early,late,swap,45),b=exchange(answer,early,late,swap,100);
        passed&=a.changed>0 && b.changed>0 && a.gaps+b.gaps>a.clashes+b.clashes;
    }
    short_figure(answer);long_memory(answer);
    sprout_free(early);sprout_free(late);sprout_free(answer);
    assert(passed);
    puts("PASS: A/B replies follow the other player's audio; first pass, mute, Q and block invariance");
}
