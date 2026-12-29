// Real stereo output, isolated A left and B right. These are synthetic
// transients or steady test signals. No devices or external assets.
#include "Sprout.h"
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <assert.h>
enum { Max=9000, Step=3000, Bar=16 };
static float l[Max],r[Max],test[Max],zero[Max];
static DSP* make_lane(int step,int bars,int right,int late,int sustained,int silentEnd){
    DSP*d=sprout_new();assert(d);
    const int book[]={0,(4<<8)|1,(5<<8)|5};
    sprout_meter_book(d,book,3);
    for(int i=0;i<bars*Bar;i++){
        memset(test,0,sizeof test);
        int begin=i%Bar>=Bar-silentEnd?step:i%4==2?late:0;
        for(int j=begin;j<step;j++){
            float env=sustained?1.f:expf(-.0039f*(j-begin));
            test[j]=.09f*env*sinf(.13f*(j-begin));
        }
        assert(sprout_add(d,right?zero:test,right?test:zero,step,48000,0));
    }
    sprout_set(d,0,7200000/step);sprout_set(d,5,100);
    sprout_set(d,1,100);sprout_set(d,12,bars*Bar);sprout_set(d,31,Bar);sprout_prepare(d);
    return d;
}
static DSP* lane(int step,int bars,int right,int late,int sustained){
    return make_lane(step,bars,right,late,sustained,0);
}
static void preset(DSP*d,int slot,int depth){
    sprout_set(d,15,slot);sprout_set(d,3,depth);
    sprout_set(d,6,0);sprout_set(d,8,7291);
}
static void block(DSP*d,int step,int n){
    for(int i=0;i<step;i+=n)sprout_run(d,step-i<n?step-i:n,l+i,r+i);
}
static float peak(float*buf,int n){
    float m=0;for(int i=0;i<n;i++){assert(isfinite(buf[i]));m=fmaxf(m,fabsf(buf[i]));}return m;
}
static int onset(int step,int slot,int late,int compare,int odd){
    DSP*d=lane(step,1,0,late,0);
    preset(d,slot,94);sprout_set(d,13,compare);
    if(odd)sprout_meter(d,(1<<24)|(7<<8)|21,0);
    sprout_reset(d);
    int start=-1;
    for(int k=0;k<5;k++){
        block(d,step,243);
        int i=0;while(i<step && fabsf(l[i])<.006f)i++;
        assert(i<step);
        if(k==2)start=i;
        if(k==0 || k==4)assert(i<90);
    }
    sprout_free(d);
    return start;
}
static void time_check(void){
    int slow=onset(7200,JazzSwing,0,0,0),fast=onset(Step,JazzSwing,0,0,0);
    int late=onset(7200,JazzSwing,1950,0,0);
    int plain=onset(7200,0,1950,0,0);
    int original=onset(7200,JazzSwing,0,1,0),odd=onset(7200,JazzSwing,0,0,1);
    printf("Swing offsets: 100 BPM %d, 240 BPM %d, late attack %d vs %d, compare %d, 7/8 %d\n",slow,fast,late,plain,original,odd);
    assert(slow>1200 && slow<1750 && fast<160 && late==plain);
    assert(original<90 && odd<90);
}
static void ride_and_handoff(void){
    // In 3/4, beat two keeps its skip on every bar, including the
    // second measure of a long source. Do not count through the bar.
    int step=7200;
    DSP*d=lane(step,2,0,0,0);
    sprout_meter(d,(3<<8)|1,0);
    preset(d,JazzSwing,100);sprout_set(d,6,1);sprout_reset(d);
    for(int m=0;m<2;m++){
        int attacks[3]={0};
        for(int i=0;i<12;i++){
            block(d,step,191);
            if(i%4!=2)continue;
            int j=0;while(j<step && fabsf(l[j])<.006f)j++;
            assert(j<step);
            attacks[i/4]=j;
        }
        printf("3/4 swing offbeat offsets %d %d %d\n",attacks[0],attacks[1],attacks[2]);
        assert(attacks[1]>attacks[0]+120 && attacks[1]>attacks[2]+120);
    }
    sprout_free(d);

    // A real gap at the end of the bar moves the transfer to the last
    // active pulse. The transfer must not fill the gap with a new hit.
    DSP*a=make_lane(Step,1,0,0,0,4),*b=make_lane(Step,1,1,0,0,4);
    sprout_pair(a,b);preset(a,JazzTrade,100);preset(b,JazzTrade,100);sprout_reset(a);
    for(int m=0;m<8;m++){
        for(int j=0;j<Bar;j++){
            block(a,Step,149);
            if(m%4==3 && j==11){
                float in=peak(m==3?r:l,Step),out=peak(m==3?l:r,Step);
                assert(in>out*1.5f && in>.05f);
            }
            if(j>=12)assert(peak(l+440,Step-440)<.00001f && peak(r+440,Step-440)<.00001f);
        }
    }
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    puts("PASS: 3/4 skip anchored to beat two, silent final beat moves the handoff earlier without a new note");
}
static void trades(int bars,int mixed){
    DSP*a=lane(Step,1,0,0,0),*b=lane(Step,bars,1,0,0);
    sprout_pair(a,b);
    preset(a,JazzTrade,100);preset(b,JazzTrade,100);
    if(mixed){
        sprout_meter_sequence(a,1u|(2u<<6),0);
        sprout_meter_sequence(b,1u|(2u<<6),0);
    }
    sprout_reset(a);
    int ticks=0;
    for(int m=0;m<9;m++){
        int count=mixed && m%2?20:Bar;
        float ea=0,eb=0;
        for(int j=0;j<count;j++,ticks++){
            block(a,Step,137);
            float left=peak(l,Step),right=peak(r,Step);
            if(j==0){
                // Outgoing stereo tails differ during the join. Verify the
                // attack in the first two milliseconds on both channels.
                assert(peak(l,96)>.01f && peak(r,96)>.01f);
                assert(fabsf(left-right)<.01f*fmaxf(left,right));
            }
            else{ea+=left;eb+=right;}
            if(m%4==3 && j==count-1){
                float incoming=m<4?right:left,outgoing=m<4?left:right;
                printf(" [handoff %.3f -> %.3f]",outgoing,incoming);
                assert(incoming>outgoing*1.5f);
            }
            SproutCursor ca,cb;
            assert(sprout_cursor(a,ticks*Step,&ca) && sprout_cursor(b,ticks*Step,&cb));
            assert(ca.pulse==j && cb.pulse==(mixed?j:Bar*(m%bars)+j));
            assert(ca.frame==ticks*Step && cb.frame==ca.frame);
            if(!j)assert(ca.clip==ca.source && cb.clip==cb.source);
            if(!j && !mixed){
                assert((int)((ca.seed>>44)&7u)==m%8);
                assert((int)((cb.seed>>44)&7u)==(m-m%bars)%8);
            }
        }
        printf(" %d %.2f/%.2f",m+1,ea,eb);
        assert(m%8<4 ? ea>1.40f*eb:eb>1.40f*ea);
    }
    puts("\nPASS: four real bars per solo, independent of recording length and alternating signatures");
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
}
static void vocabulary(void){
    DSP*d=lane(Step,1,0,0,0);
    float volume[4]={0};
    for(int slot=JazzSwing;slot<=JazzTrade;slot++){
        preset(d,slot,95);sprout_reset(d);
        int rolls=0;
        for(int i=0;i<8*Bar;i++){
            block(d,Step,257);
            assert(sprout_get(d,9)==i%Bar);
            volume[slot-JazzSwing]+=peak(l,Step);
            if(sprout_get(d,18))rolls++;
            if(i%Bar==0){
                SproutCursor c;assert(sprout_cursor(d,i*Step,&c));
                uint64_t marks=sprout_cursor_accents(d,&c);
                assert(!(marks&1u) && !(marks>>16));
            }
        }
        if(slot==JazzSwing || slot==JazzBrush)assert(!rolls);
        uint64_t saved=sprout_performance(d);
        if(slot==JazzTrade)assert((saved>>44)==7u);
        sprout_set(d,6,1);
        float copy[Bar*Step];
        for(int i=0;i<Bar;i++){block(d,Step,187);memcpy(copy+i*Step,l,sizeof(float)*Step);}
        sprout_set(d,8,921);
        sprout_set_performance(d,saved);sprout_reset(d);
        for(int i=0;i<Bar;i++){
            block(d,Step,91);int skip=i?0:88;
            assert(!memcmp(copy+i*Step+skip,l+skip,sizeof(float)*(Step-skip)));
        }
        sprout_set(d,1,0);sprout_reset(d);block(d,Step,287);
        assert(!peak(l,Step) && !peak(r,Step));
        sprout_set(d,1,100);
    }
    for(int i=0;i<4;i++)for(int j=0;j<i;j++)assert(fabsf(volume[i]-volume[j])>.001f);
    sprout_free(d);
    d=lane(Step,1,0,0,1);preset(d,JazzBrush,100);sprout_reset(d);
    for(int i=0;i<3*Bar;i++){
        block(d,Step,239);
        assert(peak(l+Step-300,300)>.035f && !sprout_get(d,18));
    }
    sprout_free(d);
    puts("PASS: four distinct jazz responses, Q replay, mute, accent bounds and continuous brush tails");
}
static void phrasing(void){
    DSP*d=lane(Step,1,0,0,0);
    preset(d,JazzSwing,100);sprout_set(d,6,1);
    float v[Bar];
    for(int k=0;k<2;k++){
        // 3+2+2 and 2+2+3. The light skip is the LAST eighth within
        // the group of three, regardless of its position in the bar.
        sprout_meter(d,(1<<24)|(7<<8)|(k?21:41),0);
        sprout_reset(d);
        for(int i=0;i<14;i++){
            block(d,Step,211);
            v[i]=peak(l,Step);
            int j=0;while(j<Step && fabsf(l[j])<.006f)j++;
            assert(j<96 && !sprout_get(d,18));
        }
        int start=k?8:0;
        printf(" 7/8 group %d: middle %.4f, end %.4f\n",start,v[start+2],v[start+4]);
        assert(v[start+4]>1.70f*v[start+2]);
    }
    sprout_free(d);
    d=lane(Step,1,0,0,1);
    float reference[Bar*Step];
    for(int k=0;k<=7;k++){
        preset(d,k?JazzSwing+k-1:0,100);sprout_reset(d);
        for(int i=0;i<Bar;i++){
            block(d,Step,k?133:259);
            if(k)assert(!memcmp(reference+i*Step,l,Step*sizeof(float)));
            else memcpy(reference+i*Step,l,Step*sizeof(float));
        }
    }
    sprout_free(d);
    puts("PASS: odd swing follows the three-eighth group and all seven styles preserve sustained wash bit-for-bit");
}
// Same B, seed, tempo, gain and number of hits. Move only A's four
// loud strokes. Deliberately leave its other strokes present and quiet.
static DSP* caller(int loud){
    DSP*d=sprout_new();assert(d);
    for(int i=0;i<Bar;i++){
        float scale=(i/4==loud || loud<0)?.12f:.006f;
        for(int j=0;j<Step;j++)test[j]=scale*expf(-.004f*j)*sinf(.13f*j);
        assert(sprout_add(d,test,zero,Step,48000,0));
    }
    sprout_set(d,0,7200000/Step);sprout_set(d,5,100);
    sprout_set(d,1,100);sprout_set(d,12,Bar);sprout_set(d,31,Bar);sprout_prepare(d);
    return d;
}
static void interaction(int slot){
    float energy[2][4]={{0}},down[2]={0};
    for(int k=0;k<2;k++){
        DSP*a=caller(1+k),*b=lane(Step,1,1,0,0);
        sprout_pair(a,b);preset(a,slot,0);preset(b,slot,100);sprout_reset(a);
        for(int bar=0;bar<6;bar++){
            for(int j=0;j<Bar;j++){
                block(a,Step,k?127:311);
                if(!bar)continue;
                float p=peak(r,Step);assert(isfinite(p) && p>0);
                if(j%4)energy[k][j/4]+=p;
                if(!j){
                    SproutCursor c;assert(sprout_cursor(b,bar*Bar*Step,&c));
                    assert(c.pulse==0 && c.source==c.clip && c.frame==bar*Bar*Step);
                    assert(peak(r,96)>.01f);
                    // The last roll can still ring through the join.
                    // Compare the new stroke clear of its first 88 samples.
                    down[k]+=peak(r+96,Step-96);
                }
            }
            if(bar){
                unsigned roles=(unsigned)(sprout_performance(b)>>32);
                printf(" %02x",roles&255u);
                assert(((roles>>(2*(1+k)))&3u)==3u);
                assert(((roles>>(2*(2+k)))&3u)==2u);
            }
        }
        printf("  slot %d, call %d -> offbeats %.3f %.3f %.3f %.3f\n",slot,k+2,
               energy[k][0],energy[k][1],energy[k][2],energy[k][3]);
        sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    }
    assert(fabsf(down[0]-down[1])<.0002f);
    assert(energy[0][2]>energy[1][2]*1.1f);
    assert(energy[1][3]>energy[0][3]*1.1f);
}
static void neutral(int slot,int depth,int lock,int mute){
    float trace[4*Bar];
    for(int k=0;k<2;k++){
        DSP*a=caller(k+1),*b=lane(Step,1,1,0,0);
        sprout_pair(a,b);preset(a,slot,0);preset(b,slot,depth);
        if(lock)sprout_set(b,6,1);
        if(mute)sprout_set(a,1,0);
        sprout_reset(a);
        for(int i=0;i<4*Bar;i++){
            block(a,Step,149);float p=peak(r,Step);
            if(k)assert(fabsf(trace[i]-p)<.00001f);
            else trace[i]=p;
        }
        sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    }
}
int main(void){
    neutral(JazzBop,0,0,0);neutral(JazzBop,100,1,0);neutral(JazzBrush,100,0,1);
    puts("PASS: no interaction at zero depth, while locked, or with a silent caller");
    for(int j=JazzSwing;j<=JazzBrush;j++)interaction(j);
    time_check();ride_and_handoff();trades(4,0);trades(1,1);vocabulary();phrasing();}
