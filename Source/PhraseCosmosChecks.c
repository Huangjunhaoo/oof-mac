// Exercise the phrase programs through the public stereo engine. All
// signals are calibration data. No audio driver or library is required.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
enum { N=96000, Step=6000 };
static float left[N],right[N],srcL[N],srcR[N],baseL[N],baseR[N],saved[2*N];
static DSP* rig(void){
    DSP*d=sprout_new();
    assert(d);
    static float shot[Step];
    for(int i=0;i<Step;i++)shot[i]=.09f*cosf(i*.04f);
    for(int i=0;i<16;i++)assert(sprout_add(d,shot,shot,Step,48000,0));
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);sprout_track_gain(d,0);
    assert(sprout_loop_load(d,srcL,srcR,N,48000,1));
    return d;
}
static void play(DSP*d,int n,int block){
    for(int i=0;i<n;i+=block)sprout_run(d,n-i<block?n-i:block,left+i,right+i);
    for(int i=0;i<n;i++){
        assert(isfinite(left[i]) && isfinite(right[i]));
        assert(fabsf(left[i])<.991f && fabsf(right[i])<.991f);
    }
}
static void mode(DSP*d,int m){sprout_loop_playback(d,1,100,100,100,0,0,m);}
static void split(int kind,int den){
    DSP*d=rig();mode(d,kind);sprout_reset(d);
    int span=N*(den-1)/den;
    for(int lap=0;lap<den;lap++){
        play(d,N,lap%2?317:83);
        assert(!memcmp(left,srcL,sizeof left));
        for(int i=0;i<N;i++){
            int x=(i+lap*N)%span;
            if(x>=48 && x<span-160 && fabsf(right[i]-srcR[x])>=.00002f){
                printf("m %d lap %d frame %d expected(%d) %f actual %f normal %f\n",kind,lap,i,x,srcR[x],right[i],srcR[i]);assert(0);
            }
        }
        SproutLoopCursor c;
        assert(sprout_loop_cursor(d,-1,&c) && c.dual && c.active);
        double expected=((lap+1)*N-1)%span/(double)N;
        assert(fabs(c.second-expected)<.002);
        assert(c.position>.998);
        if(lap==den-1)assert(fabsf(left[500]-srcL[500])+fabsf(right[500]-srcR[500])<.00002f);
    }
    sprout_free(d);
    printf("PASS: %d/%d original left, right wraps at %d, exact reunion after %d laps\n",den-1,den,span,den-1);
}
static void glitch(int kind,int count){
    DSP*d=rig();mode(d,kind);sprout_reset(d);
    play(d,N,147);
    memcpy(baseL,left,sizeof left);memcpy(baseR,right,sizeof right);
    assert(memcmp(baseL,srcL,sizeof left) && memcmp(baseR,srcR,sizeof right));
    int separated=0;
    for(int i=0;i<count;i++){
        // Every reselection happens on an exact phrase subdivision.
        int j=i*(N/count);
        assert(fabsf(left[j])+fabsf(right[j])<.00001f);
        int k=j+N/count-700;
        if(k>N-40000){
            SproutLoopCursor c;
            assert(sprout_loop_cursor(d,k,&c) && c.dual && c.active);
            assert(fabsf(c.end-c.start-1.f/count)<.00001f);
            if(fabsf(c.second-c.position)>.02)separated++;
        }
    }
    assert(separated);
    assert(sprout_copy(d,saved,N)==N);
    for(int i=0;i<N;i++)assert(saved[2*i]==left[i] && saved[2*i+1]==right[i]);
    play(d,N,511);
    for(int i=0;i<N;i++)assert(fabsf(left[i]-baseL[i])+fabsf(right[i]-baseR[i])<.00002f);
    sprout_reset(d);play(d,N,43);
    assert(!memcmp(left,baseL,sizeof left) && !memcmp(right,baseR,sizeof right));
    sprout_set(d,6,0);play(d,N,235);
    assert(memcmp(left,baseL,sizeof left) && memcmp(right,baseR,sizeof right));
    mode(d,0);play(d,N,173);
    assert(!memcmp(left+192,srcL+192,(N-192)*4) && !memcmp(right+192,srcR+192,(N-192)*4));
    sprout_free(d);
    printf("PASS: Glitch %d clock edges, stereo draws, Q, host block invariance, capture, clean return\n",count);
}
static void isolated(void){
    DSP*d=rig(),*b=rig();sprout_pair(d,b);sprout_track_gain(d,70);sprout_track_gain(b,80);
    sprout_loop_playback(d,0,100,100,100,0,0,0);sprout_reset(d);play(d,N,225);
    memcpy(baseL,left,sizeof left);memcpy(baseR,right,sizeof right);
    for(int i=1;i<=4;i++){
        sprout_loop_playback(d,1,100,0,100,0,0,i);sprout_reset(d);play(d,N,109);
        assert(!memcmp(left,baseL,sizeof left) && !memcmp(right,baseR,sizeof right));
        sprout_loop_playback(d,1,100,100,0,90,99,i);sprout_reset(d);play(d,N,231);
        assert(!memcmp(left,baseL,sizeof left) && !memcmp(right,baseR,sizeof right));
    }
    sprout_pair(d,NULL);sprout_free(b);sprout_free(d);
    puts("PASS: phrase volume and density zero leave both A/B tracks sample-identical");
}
static void two_bars(void){
    // The shorter head must cross a bar boundary, not restart every bar.
    DSP*d=rig();
    assert(sprout_loop_load(d,srcL,srcR,N,24000,2));
    for(int kind=LoopSeven;kind<=LoopThree;kind++){
        mode(d,kind);sprout_reset(d);
        int span=kind==LoopSeven?168000:144000;
        for(int bar=0;bar<4;bar++){
            play(d,N,173+bar);
            for(int i=320;i<N-320;i+=2){
                int x=(bar*N+i)%span;
                if(x<320 || x>span-320)continue;
                assert(fabsf(left[i]-srcL[((bar%2)*N+i)/2])<.0001f);
                if(fabsf(right[i]-srcR[x/2])>=.0001f){
                    printf("mode %d bar %d i %d x %d exp %f actual %f next %f prev %f\n",kind,bar,i,x,srcR[x/2],right[i],srcR[x/2+1],srcR[x/2-1]);
                    assert(0);
                }
            }
        }
    }
    sprout_free(d);
    puts("PASS: 24 kHz two-bar phrase wraps over its full duration, not per bar");
}
static void solo_paths(void){
    for(int unison=0;unison<2;unison++){
        DSP*d=rig();
        if(unison){
            Unison*u=sprout_unison_new(1);
            assert(u && sprout_unison_event(u,.5));
            assert(sprout_unison_part(u,0,srcL,srcR,Step,48000,1));
            sprout_unison_publish(d,u);sprout_unison_follow(d,100);sprout_unison_mode(d,0);
        }else{
            assert(sprout_material(d,srcL,Step,48000,8));
        }
        sprout_material_mix(d,100,!unison);
        for(int i=0;i<=LoopGlitch6;i++){
            // Let the solo-monitor crossfade complete before switching the
            // audible phrase on. U launches at reset and needs no preroll.
            if(!unison){
                sprout_loop_playback(d,1,100,0,100,0,0,0);
                sprout_reset(d);play(d,N,97);
            }
            mode(d,i);if(unison)sprout_reset(d);
            play(d,N,101+i*2);
            if(unison)assert(sprout_unison_hits(d)==1);
            else assert(sprout_material_hits(d)>0);
            if(!i){
                double energy=0;
                for(int j=0;j<N;j++)energy+=fabs(left[j])+fabs(right[j]);
                assert(energy>1);
                memcpy(baseL,left,sizeof left);memcpy(baseR,right,sizeof right);
            }else{
                int start=-1,end=-1;float peak=0;
                for(int j=0;j<N;j++){
                    float e=fabsf(left[j]-baseL[j])+fabsf(right[j]-baseR[j]);
                    if(e>0){if(start<0)start=j;end=j;peak=fmaxf(peak,e);}
                }
                if(start!=-1)printf("U=%d mode %d difference [%d,%d] peak %f\n",unison,i,start,end,peak);
                assert(!memcmp(left,baseL,sizeof left) && !memcmp(right,baseR,sizeof right));
            }
        }
        sprout_free(d);
    }
    puts("PASS: all modes leave solo small sounds and full-follow U sample-identical");
}
static void switching(void){
    DSP*d=rig();
    mode(d,0);sprout_reset(d);play(d,17771,114);
    for(int i=1;i<42;i++){
        sprout_loop_playback(d,1,100,100,75,55,92,i%5);
        play(d,7137,173);
        for(int j=1;j<192;j++)
            assert(fabsf(left[j]-left[j-1])+fabsf(right[j]-right[j-1])<.06f);
    }
    sprout_loop_clear(d);play(d,N,333);
    for(int i=256;i<N;i++)assert(!left[i] && !right[i]);
    sprout_free(d);
    puts("PASS: mid-phrase switch ramps, edits, clear with no residual samples");
}
int main(void){
    setbuf(stdout,NULL);
    for(int i=0;i<N;i++){
        srcL[i]=.14f*cos(i*.039+.31*sin(i*.00077));
        srcR[i]=.12f*sin(i*.054+.51*cos(i*.0071));
    }
    split(LoopSeven,8);split(LoopThree,4);
    glitch(LoopGlitch8,8);glitch(LoopGlitch6,6);isolated();switching();two_bars();solo_paths();
}

