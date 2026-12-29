// Direct per-stroke tests. Public-API playback, masks, Q and routing live
// in SpreadChecks.c. No device, file fixtures, or test hooks in production.
#include "Sprout.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>
#include <stdio.h>
#define SR 48000
#include "PhraseTypes.h"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#define sprout_fx_default stack_check_fx_default
#include "FXBus.h"
#undef sprout_fx_default
#include "Live.h"
#pragma clang diagnostic pop
static double rnd(uint32_t s,int lane){
    uint32_t a=s+lane*0x9e3779b9u;
    a ^= a >> 16;a*=0x7feb352d;a ^= a >> 15;a*=0x846ca68b;a ^= a >> 16;
    return a*(1./4294967296.);
}

enum { Samples=16320, Frames=Samples+SpreadFrames, Draws=8192, Period=120 };
static Material bank;
static float input[Samples],mid[Frames],side[Frames];
static LiveSlot clip={.data=input,.length=Samples,.capacity=Samples};
static DubSlot slot={.clip=&clip,.material=1,.role=2};
static unsigned example[16],wide;
static DubReader begin(unsigned seed,int level){
    DubReader r={.slot=&slot,.remaining=Samples,.velocity=1};
    material_spread_begin(&bank,&r,level,seed,spread_phrase(0,0,0));
    assert(r.remaining>=Samples && r.remaining<=Frames);
    return r;
}

static int render(unsigned seed){
    DubReader r=begin(seed,100);
    int n=r.remaining;
    for(int i=0;i<n;i++){
        side[i]=0;
        mid[i]=material_spread_next(&bank,&r,&side[i]);
        float left=mid[i]+side[i],right=mid[i]-side[i];
        assert(isfinite(left) && isfinite(right) && fabsf(left)<.5f && fabsf(right)<.5f);
        r.remaining--;
    }
    assert(r.pos==Samples && r.remaining==0);
    return n;
}

// Two isolated pulse centres reveal both delay and speed of the duplicate
// without confusing a moving chorus, fixed echo or the main voice for it.
static double centre(int origin,int n){
    double moment=0,power=0;
    for(int i=origin+192;i<n && i<origin+SpreadFrames;i++){
        double e=mid[i]*mid[i]+side[i]*side[i];
        moment+=i*e;power+=e;
    }
    assert(power>.0001);
    return moment/power;
}
static void doubled(unsigned seed,int exaggerated){
    SpreadReader s=begin(seed,100).spread;
    assert(s.kind==SpreadDouble);
    int first=480,second=Samples-480;
    memset(input,0,sizeof input);
    for(int i=-24;i<=24;i++)input[first+i]=input[second+i]=.25f*(1-fabsf(i/24.f));
    int n=render(seed);
    assert(mid[first]>.05 && mid[second]>.05);
    double a=centre(first,n),b=centre(second,n),rate=(second-first)/(b-a);
    assert(fabs(rate-s.doubleRate)<.00005);
    assert(fabs(a-first-s.doubleDelay)<40);
    if(exaggerated)assert(a-first>SR*.035-12);
}
static void sound(void){
    for(int i=0;i<Samples;i++)input[i]=.25f*sinf(6.28318530718f*(i%Period)/Period);
    for(int mask=1;mask<16;mask++){
        render(example[mask]);
        double stereo=0,power=0,motion=0,lo=1e6,hi=0,prior=0;
        for(int i=SpreadFrames;i<Samples;i++){
            double m=mid[i],s=side[i],dm=m-mid[i-Period],ds=s-side[i-Period];
            stereo+=s*s;power+=m*m+s*s;motion+=dm*dm+ds*ds;
            if(mid[i-1]<=0 && m>0){
                double at=i-m/(m-mid[i-1]);
                if(prior){lo=fmin(lo,at-prior);hi=fmax(hi,at-prior);}
                prior=at;
            }
        }
        assert(power>1);
        if(mask==SpreadPan)assert(motion==0 && stereo>1.e-8);
        if(mask==SpreadChorus)assert(motion/power>1.e-6 && stereo/power>.0001);
        if(mask==SpreadVibrato)assert(stereo==0 && hi-lo>.25 && hi<Period*1.2 && lo>Period*.8);
    }
    doubled(example[SpreadDouble],0);doubled(wide,1);
    puts("PASS: per-mask audio bounds, pan, moving chorus, vibrato pitch excursion, delayed detuned copy");
}
// The speed offset accumulates over a long note. Check the read distance
// at the very last output frame, where drift can exhaust the ring buffer.
static void longNotes(void){
    const int length=MaterialSeconds*SR;
    DubSlot held={.role=MaterialLong};
    int faster=0,slower=0;
    for(unsigned seed=1;seed<=Draws;seed++){
        DubReader r={.slot=&held,.remaining=length,.velocity=1};
        material_spread_begin(&bank,&r,100,seed,spread_phrase(0,0,0));
        const SpreadReader*s=&r.spread;
        if(!(s->kind&SpreadDouble))continue;
        double end=r.remaining-1;
        double read=(end-s->doubleDelay)*s->doubleRate;
        assert(read>=length && end-read>1 && end-read<SpreadFrames-1);
        if(s->doubleRate>1)faster++;
        if(s->doubleRate<1)slower++;
    }
    assert(faster>0 && slower>0);
    puts("PASS: sustained Doubler drift stays inside the delay line through tail completion");
}
// Independent reference for the moving stereo delay pair.
static void chorus(void){
    unsigned seed=example[SpreadChorus];
    SpreadReader s=begin(seed,100).spread;
    assert(s.kind==SpreadChorus);
    float depth=.69f+.31f*(float)rnd(seed,418);
    assert(s.chorusGain==.50f*depth && s.dry==1.f-.89f*s.chorusGain);
    memset(input,0,sizeof input);
    for(int i=0;i<Samples;i+=2048)input[i]=.25f;
    int frames=render(seed);
    assert(frames==Samples+870);
    for(int i=0;i<frames;i++){
        double phase=6.283185307179586*(rnd(seed,415)+i*(.65+1.02*rnd(seed,414))/SR);
        float sweep=(74.f+166.f*depth)*(float)cos(phase);
        float dryHit=i<Samples?s.dry*input[i]:0;
        for(int sign=-1;sign<=1;sign+=2){
            float delay=624+sign*sweep;
            int j=i-(int)delay;
            float a=j>=0 && j<Samples?input[j]:0;
            float b=j>=1 && j<=Samples?input[j-1]:0;
            float ref=dryHit+s.chorusGain*(a+(b-a)*(delay-(int)delay));
            assert(fabsf(mid[i]+sign*side[i]-ref)<.00001f);
        }
    }
    puts("PASS: independent per-hit depth and phase match the stereo chorus samples");
}
// Check the same hit on the downbeat, a group boundary, an ordinary
// beat and an offbeat. Only offbeats can get the longer duplicate.
static void gestures(void){
    const SpreadPhrase positions[]={spread_phrase(1,1,1),spread_phrase(0,1,1),
                                    spread_phrase(0,0,1),spread_phrase(0,0,0)};
    const float reach[]={.36f,.62f};
    int replies=0;
    for(unsigned seed=1;seed<=Draws;seed++){
        SpreadReader ref=begin(seed,100).spread;
        float pan=.5f*(ref.right*ref.right-ref.left*ref.left);
        for(int j=0;j<4;j++){
            DubReader r={.slot=&slot,.remaining=Samples};
            material_spread_begin(&bank,&r,100,seed,positions[j]);
            SpreadReader s=r.spread;
            assert(s.kind==ref.kind && s.chorus.x==ref.chorus.x);
            float actual=.5f*(s.right*s.right-s.left*s.left);
            float pos=(float)(2.*rnd(seed,413)-1.);
            float base=(s.kind&SpreadPan)?pos*(1.4f-.6f*fabsf(pos)):0;
            if(j<2)assert(fabsf(actual-base*reach[j])<1.e-6f);
            else {
                assert(fabsf(actual)+1.e-6f>=1.18f*fabsf(base));
                assert(fabsf(actual)<=fabsf(pan)+1.e-6f && actual*pan>=0);
            }
            if(j<3)assert(s.doubleDelay<=.02501f*SR);
            else if(s.doubleDelay>.03f*SR)replies++;
        }
    }
    assert(replies>0);
    puts("PASS: centred downbeats and group starts, longer doubles only on offbeats");
}
static void natural(void){
    int sizes[101][5]={{0}},left=0,right=0,choruses=0;
    double sum[101][3]={{0}};
    float lo[3]={1,1,1},hi[3]={0};
    assert(!begin(1,0).spread.kind);
    for(unsigned seed=1;seed<=Draws;seed++){
        SpreadReader last={0};
        for(int p=1;p<=100;p++){
            SpreadReader s=begin(seed,p).spread;
            assert(s.kind>0 && s.kind<16 && (s.kind&last.kind)==last.kind);
            sizes[p][__builtin_popcount(s.kind)]++;
            // The supporting vibrato backs off when the chorus joins.
            // Measure the underlying depth draw separately in this case.
            float depth[]={s.chorusDepth,s.vibratoDepth,s.doubleDepth};
            float old[]={last.chorusDepth,last.vibratoDepth,last.doubleDepth};
            if(s.kind&SpreadChorus)depth[1]/=.46f;
            if(last.kind&SpreadChorus)old[1]/=.46f;
            for(int i=0;i<3;i++){
                if(!(s.kind&(SpreadChorus<<i))){assert(!depth[i]);continue;}
                assert(depth[i]>=.0047f*p && depth[i]<=.01f*p+1e-6f && depth[i]>old[i]);
                if(p==100){lo[i]=fminf(lo[i],depth[i]);hi[i]=fmaxf(hi[i],depth[i]);}
            }
            sum[p][0]+=s.chorusDepth;sum[p][1]+=s.vibratoDepth;sum[p][2]+=s.doubleDepth;
            float diff=s.right-s.left,prior=last.right-last.left;
            assert(fabsf(s.left*s.left+s.right*s.right-2)<1.e-5f);
            assert(fabsf(diff)+1.e-6f>=fabsf(prior) && diff*prior>=0 && s.left>=0 && s.right>=0);
            if(s.left==0 || s.right==0)assert(p>=42 && !(s.kind&SpreadDouble));
            if(!(s.kind&SpreadPan))assert(!diff);
            if(s.kind&SpreadDouble){
                float ms=s.doubleDelay*1000.f/SR;
                assert(ms>=11.99f && ms<39.01f && s.doubleRate>.99f && s.doubleRate<1.01f);
                if(s.kind&(SpreadChorus|SpreadVibrato)){
                    assert(ms>=15.99f && ms<=22.01f);
                    assert(hypotf(s.doubleLeft,s.doubleRight)<.4f);
                }
                if(p<=76)assert(ms<=25.01f);
            }
            if(p==100 && !example[s.kind])example[s.kind]=seed;
            if(p==100 && s.kind==SpreadDouble && s.doubleDelay>.035f*SR)wide=seed;
            last=s;
        }
        // Repeating a seed must reproduce the same placement and phase.
        DubReader r={.slot=&slot,.remaining=Samples};
        SpreadPhrase phrase=spread_phrase(0,0,0);
        material_spread_begin(&bank,&r,100,seed,phrase);
        SpreadReader s=r.spread;
        assert(s.left==last.left && s.right==last.right);
        left+=s.left>s.right;right+=s.left<s.right;
        if(s.kind&SpreadChorus){
            double phase=6.283185307179586*rnd(seed,415);
            assert(fabs(s.chorus.x-cos(phase))<1e-8 && fabs(s.chorus.y-sin(phase))<1e-8);
            assert(s.chorusGain>.29 && s.chorusGain<=.5);
            choruses++;
        }
    }
    for(int p=1;p<=100;p++){
        for(int i=0;i<3;i++)assert(sum[p][i]>sum[p-1][i]);
        if(!(p%25))printf("Natural %d%%: 1/2/3/4 effects %d/%d/%d/%d of %d\n",
            p,sizes[p][1],sizes[p][2],sizes[p][3],sizes[p][4],Draws);
    }
    assert(lo[0]<.72 && lo[1]<.58 && lo[2]<.51);
    for(int i=0;i<3;i++)assert(hi[i]>.96);
    for(int i=1;i<16;i++)assert(example[i]);
    assert(wide && left>Draws*.4 && right>Draws*.4 && choruses>Draws*.3);
    assert(sizes[10][1]>Draws*.60 && sizes[100][1]>Draws*.12);
    assert(sizes[100][2]>Draws*.45 && sizes[100][3]>Draws*.10 && sizes[100][4]<Draws*.06);
    puts("PASS: Natural per-hit chorus and pan, rising average depths and sparse stacked doubles");
}
// Count the tails of the pan distribution separately from overall width.
// A few hits may go all the way out. Most should still sit between speakers.
static void placements(void){
    enum {Trials=100000};
    int dial[]={25,64,100},previousEdges=0,previousMoves=0;
    unsigned cross[2]={0};
    DubSlot held=slot;held.role=MaterialLong;
    SpreadPhrase p=spread_phrase(0,0,0);
    for(int i=0;i<3;i++){
        int edges[2]={0},moves[2]={0};
        for(unsigned seed=1;seed<=Trials;seed++){
            DubReader hit={.slot=&slot,.remaining=Samples};
            material_spread_begin(&bank,&hit,dial[i],seed,p);
            SpreadReader s=hit.spread;
            assert(!s.glideRate);
            if(s.left==0 || s.right==0)edges[s.left==0]++;
            DubReader note={.slot=&held,.remaining=SR};
            material_spread_begin(&bank,&note,dial[i],seed,p);
            s=note.spread;
            if(s.glideRate){
                int fromLeft=s.left>s.right;
                assert((s.kind&SpreadPan) && fromLeft==(s.endLeft<s.endRight));
                assert(s.glideRate*SR>1 && s.glideRate*SR<1.25f);
                moves[fromLeft]++;
                if(i==2 && s.kind==SpreadPan && !cross[fromLeft])cross[fromLeft]=seed;
            }
        }
        int hard=edges[0]+edges[1],travel=moves[0]+moves[1];
        if(i==0)assert(!hard && travel>Trials*.10 && travel<Trials*.30);
        else {
            assert(hard>previousEdges && hard<Trials*.10 && abs(edges[0]-edges[1])<hard*.12);
            assert(travel>previousMoves && travel<Trials*.85);
        }
        if(i==1)assert(hard>Trials*.015 && hard<Trials*.04 && travel>Trials*.4 && travel<Trials*.55);
        assert(abs(moves[0]-moves[1])<travel*.04);
        previousEdges=hard;previousMoves=travel;
        printf("Spread %d%%: offbeat hard L/R %d/%d, sustained R-to-L/L-to-R %d/%d of %d\n",
            dial[i],edges[0],edges[1],moves[0],moves[1],Trials);
    }
    // A featureless mono reference exposes any centre dip or sudden turn.
    for(int i=0;i<Samples;i++)input[i]=.25f;
    for(int j=0;j<2;j++){
        assert(cross[j]);
        DubReader r={.slot=&held,.remaining=Samples};
        p.limit=9600;
        material_spread_begin(&bank,&r,100,cross[j],p);
        assert(r.spread.glideRate && r.spread.kind==SpreadPan);
        float prior=0;
        for(int i=0;i<p.limit;i++,r.remaining--){
            float w=0,m=material_spread_next(&bank,&r,&w);
            float l=m+w,z=m-w;
            assert(fabsf(l*l+z*z-.125f)<2.e-6f);
            float progress=(j?1.f:-1.f)*(z*z-l*l)/.125f;
            if(!i)assert(progress<-.5f);
            else assert(progress>prior-1.e-6f && progress-prior<.001f);
            prior=progress;
        }
        assert(prior>.6f);
    }
    puts("PASS: rare hard pan, balanced travel, smooth constant-power motion across the actual gate");
}
int main(void){
    natural();sound();longNotes();chorus();gestures();placements();
    return 0;
}
