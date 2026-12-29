// Offline stereo probes. Only synthetic hits and sustained tones are used.
#include "Sprout.h"
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>

enum { Step=3000, Bar=16, N=Step*Bar };
enum { Kit, Ring, Rests, Sparse, Early, Late };
static float l[Step],r[Step],wave[Step],zero[Step],ref[N];
static DSP* lane(int side,int type){
    DSP*d=sprout_new();assert(d);
    const int book[]={0,(4<<8)|1,(1<<24)|(7<<8)|21};
    sprout_meter_book(d,book,3);
    for(int i=0;i<Bar;i++){
        int low=type==Ring || !(i%4);
        float level=type>=Early?(i/4==1+type-Early?.13f:.004f):.10f;
        if(type==Rests && (i==5 || i==9))level=0;
        if(type==Sparse && i%4>1)level=0;
        for(int j=0;j<Step;j++){
            float env=type==Ring?1.f:expf(-j*(low?.0018f:.0035f));
            wave[j]=level*env*sinf(6.28318531f*(low?96.f:4700.f)*j/48000.f);
        }
        assert(sprout_add(d,side?zero:wave,side?wave:zero,Step,48000,0));
    }
    sprout_set(d,0,2400);sprout_set(d,5,100);sprout_set(d,1,100);
    sprout_set(d,12,Bar);sprout_set(d,31,Bar);sprout_prepare(d);
    return d;
}
static void setup(DSP*d,int slot,int evolve){
    sprout_set(d,8,7291);sprout_set(d,15,slot);sprout_set(d,3,evolve);
    sprout_set(d,6,0);sprout_set(d,13,0);
}
static void run(DSP*d,int chunk){
    for(int i=0;i<Step;i+=chunk)sprout_run(d,Step-i<chunk?Step-i:chunk,l+i,r+i);
}
static float peak(const float*x,int n){
    float m=0;
    for(int i=0;i<n;i++){assert(isfinite(x[i]));m=fmaxf(m,fabsf(x[i]));}
    return m;
}
static int onset(const float*x){
    for(int i=0;i<Step;i++)if(fabsf(x[i])>.004f)return i;
    return Step;
}
static void contrast(void){
    DSP*d=lane(0,Kit);
    for(int slot=JazzSanders;slot<=JazzAlice;slot++){
        setup(d,slot,100);sprout_reset(d);
        float energy[8]={0},base=0,lo=0,hi=0;
        int dips=0,high=0,rolls=0;
        float triplets=0,fourth=0;
        for(int m=0;m<8;m++){
            for(int i=0;i<Bar;i++){
                run(d,173);
                float p=peak(l+96,Step-96);
                SproutCursor c;assert(sprout_cursor(d,(m*Bar+i)*Step,&c));
                assert(c.pulse==i && c.frame==(m*Bar+i)*Step);
                if(!i){
                    if(!m)base=p;
                    assert(c.clip==0 && fabsf(base-p)<.00001f && onset(l)<90);
                    uint64_t marks=sprout_cursor_accents(d,&c);
                    assert(!(marks&1u) && !(marks>>Bar));
                    unsigned phase=(unsigned)(c.seed>>44);
                    assert(phase==(slot==JazzJohn?8*m%6:m));
                }else if(!(i%4)){lo+=p;}
                else{energy[m]+=p;hi+=p;high++;dips+=p<.028f;}
                if(sprout_get(d,18)){
                    if(slot==JazzJohn)assert(i==Bar-1);
                    rolls++;
                }
                if(i%4==2)triplets+=p;
                if(i%4==3)fourth+=p;
                if(slot==JazzJohn && !m && (i==1 || i==2)){
                    int hit=onset(l);
                    printf("John Coltrane step %d: attack at +%d samples\n",i,hit);
                    assert(abs(hit-i*Step/3)<50);
                }
            }
        }
        printf("Slot %d: 8 bar offbeat peaks",slot);
        for(int i=0;i<8;i++)printf(" %.3f",energy[i]);
        printf(", low %.3f, high %.3f, quiet %d/%d, rolls %d\n",lo/24,hi/high,dips,high,rolls);
        if(slot==JazzSanders){
            assert(energy[6]>1.22f*energy[0] && energy[6]>1.15f*energy[7]);
            assert(energy[6]>energy[5] && energy[7]<.65f*energy[6]);
            assert(lo>24*.94f*base);
        }else if(slot==JazzJohn){
            printf("Fourth sixteenth relative to triplet %.3f\n",fourth/triplets);
            assert(rolls>0 && fourth<triplets*.42f);
        }
        else assert(!rolls && dips>high*.58f && hi/high<lo/24*.66f);
    }
    sprout_free(d);
    d=lane(0,Ring);setup(d,JazzAlice,100);sprout_reset(d);
    for(int i=0;i<Bar*3;i++){
        run(d,239);assert(peak(l+Step-400,400)>.091f && !sprout_get(d,18));
    }
    sprout_free(d);
    puts("PASS: rising answer, real triplet timing, sparse taps with sustained low tails");
}
// Keep the motif and the four answering roles frozen, advance the
// phrase by one measure and test both halves against that same input.
static void exchanging_halves(void){
    for(int slot=JazzSanders;slot<=JazzAlice;slot+=2){
        DSP*d=lane(0,Kit);setup(d,slot,100);sprout_set(d,6,1);
        double energy[2][2]={{0}};
        for(int k=0;k<16;k++){
            for(int m=0;m<2;m++){
                sprout_set_performance(d,((uint64_t)m<<44)|(7291u+1571u*k));
                sprout_reset(d);
                for(int i=0;i<Bar;i++){
                    run(d,193);
                    if(i%4)energy[m][i>=8]+=peak(l+96,Step-96);
                }
            }
        }
        printf("Slot %d upper taps by half bar %.3f %.3f -> %.3f %.3f\n",slot,
               energy[0][0],energy[0][1],energy[1][0],energy[1][1]);
        assert(energy[0][0]>energy[1][0]*1.04);
        assert(energy[1][1]>energy[0][1]*1.04);
        sprout_free(d);
    }
}
static void sparse_replies(void){
    DSP*d=lane(0,Sparse);
    for(int k=0;k<2;k++){
        int slot=k?JazzAlice:JazzBop;
        setup(d,slot,100);sprout_reset(d);
        int accents=0;
        for(int i=0;i<Bar*16;i++){
            run(d,169);
            if(i%4==1 && peak(l,Step)>.084f)accents++;
            if(i%4>1)assert(peak(l+440,Step-440)<.00001f);
        }
        printf("Slot %d: %d/64 responses on available offbeats, silent cells preserved\n",slot,accents);
        assert(accents>=21 && accents<48);
    }
    sprout_free(d);
}
static void recall(int slot){
    DSP*d=lane(0,Rests);setup(d,slot,100);sprout_set(d,2,100);sprout_reset(d);
    for(int i=0;i<Bar*5;i++){
        run(d,233);
        if(i%Bar==5 || i%Bar==9)assert(peak(l+440,Step-440)<.00001f);
    }
    uint64_t held=sprout_performance(d);sprout_set(d,6,1);
    for(int i=0;i<Bar;i++){run(d,239);memcpy(ref+i*Step,l,sizeof l);}
    assert(sprout_performance(d)==held);
    sprout_set(d,8,99);sprout_set_performance(d,held);sprout_reset(d);
    for(int i=0;i<Bar;i++){
        run(d,113);int skip=i?0:88;
        assert(!memcmp(ref+i*Step+skip,l+skip,(Step-skip)*sizeof(float)));
    }
    sprout_set(d,2,0);setup(d,slot,0);sprout_reset(d);
    for(int i=0;i<2*Bar;i++){
        run(d,217);assert(sprout_performance(d)==7291);
        if(i<Bar)memcpy(ref+i*Step,l,sizeof l);
        else if(i>Bar)assert(!memcmp(ref+(i-Bar)*Step,l,sizeof l));
    }
    for(int mode=0;mode<2;mode++){
        setup(d,mode?slot:0,100);sprout_set(d,13,mode);sprout_reset(d);
        for(int i=0;i<Bar;i++){
            run(d,181);
            if(!mode)memcpy(ref+i*Step,l,sizeof l);
            else assert(!memcmp(ref+i*Step,l,sizeof l));
        }
    }
    sprout_set(d,13,0);sprout_set(d,1,0);sprout_reset(d);run(d,111);
    assert(!peak(l,Step) && !peak(r,Step));sprout_free(d);
}
static void answer(int slot){
    for(int k=0;k<2;k++){
        DSP*a=lane(0,k?Late:Early),*b=lane(1,Kit);sprout_pair(a,b);
        setup(a,0,0);setup(b,slot,100);sprout_reset(a);
        for(int i=0;i<Bar*3;i++){
            run(a,173);
            if(i>=Bar && !(i%Bar)){
                unsigned roles=(unsigned)(sprout_performance(b)>>32);
                assert(((roles>>(2*(1+k)))&3u)==3u);
                assert(((roles>>(2*(2+k)))&3u)==2u);
            }
        }
        sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    }
}
static void unlike(void){
    DSP*a=lane(0,Kit),*b=lane(1,Kit);sprout_pair(a,b);
    sprout_meter_sequence(a,1u|(2u<<6),0);
    sprout_meter(b,(1<<24)|(7<<8)|21,0);
    setup(a,JazzJohn,100);setup(b,JazzJohn,100);sprout_reset(a);
    for(int i=0;i<150;i++){
        run(a,139);
        SproutCursor ca,cb;
        assert(sprout_cursor(a,i*Step,&ca) && sprout_cursor(b,i*Step,&cb));
        assert((ca.seed>>44)==(i/30*15)%6 && (cb.seed>>44)==(i/14*7)%6);
        if(!(i%30) || i%30==16)assert(!ca.pulse && onset(l)<90);
        if(!(i%14))assert(!cb.pulse && onset(r)<90);
        if(i%14==1)assert(onset(r)<90);
    }
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    puts("PASS: 4/4 + 7/8 against 7/8, continuous three-beat phase and clean downbeats");
}
int main(void){
    setbuf(stdout,NULL);contrast();unlike();sparse_replies();exchanging_halves();
    for(int j=JazzSanders;j<=JazzAlice;j++){recall(j);answer(j);}
    puts("PASS: spiritual dialogue, Q replay, zero depth, mute, silence and original comparison");
}
