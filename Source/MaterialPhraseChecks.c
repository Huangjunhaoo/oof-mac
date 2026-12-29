#include "Sprout.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <assert.h>
#include <limits.h>
#include <stdio.h>
#define SR 48000
#include "PhraseTypes.h"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
// This header defines the public default getter as well as the ramp type.
// Keep this private reader fixture linkable with the regular engine tests.
#define sprout_fx_default phrase_check_fx_default
#include "FXBus.h"
#undef sprout_fx_default
#include "Live.h"
#pragma clang diagnostic pop
static double rnd(uint32_t s,int lane){
    uint32_t a=s+lane*0x9e3779b9u;
    a ^= a >> 16;a*=0x7feb352d;a ^= a >> 15;a*=0x846ca68b;a ^= a >> 16;
    return a*(1./4294967296.);
}

#include "MaterialPhrase.h"
static int choose(const DubSlot*s,int a,int b){
    int n=0;
    for(unsigned j=0;j<4096;j++){
        int e=material_color(s,j,.9f,0,0,0);
        n+=(e==a || e==b);
    }
    return n;
}
static void colors(void){
    DubSlot neutral={0};
    DubSlot s[5]={{.burst=1},{.sustain=1},{.bass=1,.tonal=1},{.noise=1},{.tonal=1}};
    int a[]={FxRatchet,FxReverse,FxHalf,FxGrain,FxStair};
    int b[]={FxRoll,FxCatch,FxHalf,FxGrain,FxGlide};
    for(int i=0;i<5;i++){
        int before=choose(&neutral,a[i],b[i]),after=choose(&s[i],a[i],b[i]);
        assert(after>before+650);
    }
}
static void phrases(void){
    DubSlot s={.burst=1,.group=1};
    int changed[4]={0},depth[4]={0},remembered=0,mutated=0;
    for(unsigned j=1;j<=256;j++){
        MaterialForm f={0};
        for(int bar=0;bar<4;bar++){
            material_bar(&f,0,10137u*j);
            assert(f.bar==bar);
            for(int i=0;i<16;i++){
                MaterialCell e={0},prior=f.notes[1][i*4];
                int verdict=material_plan(&f,&s,58,0,i==0,i,16,0,(16*bar+i)*4,0,&e);
                assert(verdict!=0);
                changed[bar]+=verdict==2;depth[bar]+=e.depth;
                if(bar==2 && prior.depth){
                    assert(e.depth && e.effect==prior.effect);
                    remembered++;mutated+=e.depth!=prior.depth || e.count!=prior.count;
                }
            }
        }
        material_bar(&f,0,41);
        assert(f.bar==4 && !f.notes[1][52].depth);
    }
    assert(changed[0]<changed[1] && changed[2]>changed[1] && changed[3]>changed[1]);
    assert(depth[3]>depth[1] && remembered>2000 && mutated>1800);
    printf("PASS: four-bar edits %d/%d/%d/%d, %d recalls, %d adapted\n",
       changed[0],changed[1],changed[2],changed[3],remembered,mutated);
    // A gesture halfway through a 5/4 bar returns halfway through 7/8.
    MaterialForm f={0};
    material_bar(&f,0,501);material_bar(&f,0,501);
    MaterialCell a={0},b={0};
    assert(material_plan(&f,&s,100,0,0,10,20,0,104,1,&a)==2);
    material_bar(&f,0,501);
    assert(material_plan(&f,&s,100,0,0,7,14,0,172,0,&b)==2);
    assert(a.effect==b.effect && a.seed!=b.seed);
}
static void answer(void){
    DubSlot main={.burst=1},detail={.group=1,.tonal=1};
    int pairs=0;
    for(int s=0;s<128;s++){
        MaterialForm f={0};
        material_bar(&f,0,s);
        MaterialCell call={0},reply={0};
        assert(material_plan(&f,&main,100,1,0,4,16,0,16,0,&call)==2);
        if(!f.replyUntil)continue;
        assert(material_plan(&f,&detail,100,1,0,5,16,0,20,0,&reply)==0);
        assert(material_plan(&f,&detail,100,1,0,7,16,0,28,0,&reply)==2);
        assert(!f.replyUntil && call.effect!=reply.effect);pairs++;
        material_bar(&f,1,239);
        assert(!f.replyUntil && !f.leaveUntil && f.bar==0 && f.seed==s);
    }
    assert(pairs>20);
    printf("PASS: 5 timbre biases, 5/4 to 7/8 recall, %d spaces & replies, lock\n",pairs);
}
static void long_gestures(void){
    DubSlot sustained={.role=MaterialLong,.sustain=1,.tonal=1};
    int seen=0;
    for(int i=0;i<512;i++){
        MaterialForm f={0};material_bar(&f,0,i);
        MaterialCell choice={0};
        assert(material_plan(&f,&sustained,100,0,0,4,16,0,16,0,&choice)==2);
        assert(!material_fill(choice.effect));
        seen|=1<<choice.effect;
        f.bar=2;
        f.notes[0][16]=(MaterialCell){FxRoll,6,100,7};
        assert(material_plan(&f,&sustained,100,0,0,4,16,0,144,0,&choice)==2);
        assert(choice.effect==FxReverse);
    }
    assert((seen & (1<<FxBrake)) && (seen & (1<<FxGlide)));
    puts("PASS: no repeated attacks on a long recording, including recall of short rolls");
}
int main(void){colors();phrases();answer();long_gestures();}
