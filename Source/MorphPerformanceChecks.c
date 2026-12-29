// Synthetic stereo probes, no device. Render new C gestures through
// the public transport with the same press, amount and routing controls.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
enum { Step=6000, Length=16*Step, Loop=0, Kit, Speech };
static float left[Length],right[Length],ref[Length];
enum { Pulse, Steady, Late, Double };

static DSP *fixture(int kind,int lane,int shape){
    DSP*d=sprout_new();assert(d);
    float hit[Step],silent[Step]={0};
    for(int i=0;i<Step;i++){
        // Five cycles of a pulse let us test attack, level, stereo
        // alignment and pitch independently from the preset number.
        int j=i-(shape==Late?1152:shape==Double && i>=2400?2400:0);
        hit[i]=shape==Steady?.2f*sinf(i*6.28318531f/48.f):
            j>=0 && j<240?.30f*sinf(j*6.28318531f/48.f)*sinf(j*3.14159265f/240.f):0;
    }
    int count=kind==Kit?1:16;
    for(int i=0;i<count;i++)
        assert(sprout_add(d,lane==2?silent:hit,lane==1?silent:hit,Step,48000,0));
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,2,0);
    sprout_set(d,5,100);sprout_set(d,6,1);sprout_set(d,8,308);
    sprout_set(d,11,kind!=Loop);sprout_set(d,12,16);sprout_set(d,31,16);
    if(kind==Speech){
        float at[16],level[16];
        for(int i=0;i<16;i++){at[i]=i/16.f;level[i]=1;}
        assert(sprout_phrase(d,1,16,at,level));
    }
    sprout_prepare(d);
    return d;
}
static void run(DSP*d,int length,int block){
    assert(length<=Length);
    for(int i=0;i<length;i+=block)
        sprout_run(d,length-i<block?length-i:block,left+i,right+i);
    for(int i=0;i<length;i++){
        assert(isfinite(left[i]) && fabsf(left[i])<.991f);
        assert(isfinite(right[i]) && fabsf(right[i])<.991f);
    }
}
static int hits(const float*x,int n,int*start){
    int total=0,last=-400;
    for(int j=0;j<n;j++)if(fabsf(x[j])>.015f){
        if(j-last>300){
            if(start && total<4)start[total]=j;
            total++;
        }
        last=j;
    }
    return total;
}
static float peak(const float*x,int n){
    float top=0;
    for(int i=0;i<n;i++)top=fmaxf(top,fabsf(x[i]));
    return top;
}
static void begin(DSP*d,int style){
    sprout_set(d,42,style);sprout_set(d,7,2);sprout_reset(d);
}
static void performance(int kind){
    DSP*d=fixture(kind,0,Pulse);
    int at[4];
    begin(d,7);run(d,Length,233);
    assert(hits(left,Step,NULL)==1);
    assert(hits(left+Step,Step,at)==2);
    int lag=at[1]-at[0];
    assert(abs(lag-Step/2)<12);
    float ratio=peak(left+Step+Step/2,Step/2)/peak(left+Step,Step/2);
    assert(ratio>.85f && ratio<=1.f);
    memcpy(ref,left,sizeof ref);assert(!memcmp(left,right,sizeof ref));
    sprout_reset(d);run(d,Length,509);assert(!memcmp(ref,left,sizeof ref));
    // No gesture is scheduled into a subsequent ordinary step.
    sprout_set(d,7,0);run(d,Step*2,199);
    assert(hits(left+Step,Step,at)==1 && at[0]<48);
    sprout_reset(d);run(d,Length,547);memcpy(ref,left,sizeof ref);
    sprout_set(d,FXMorphAmount,0);
    for(int style=7;style<=8;style++){
        begin(d,style);run(d,Length,601);
        assert(!memcmp(left,ref,sizeof ref));
    }
    printf("PASS: source %d, double %.2f ms at %.0f%%, amount 0 dry\n",
           kind,lag/48.,ratio*100);
    sprout_free(d);
}
static void timing(void){
    const int tempo[]={60,120,240},expected[]={4080,3000,1920};
    DSP*d=fixture(Kit,0,Pulse);
    int at[4];
    for(int i=0;i<3;i++){
        int step=720000/tempo[i];
        sprout_set(d,0,tempo[i]*10);
        begin(d,7);run(d,step*2,113);
        assert(hits(left+step,step,at)==2 && abs(at[1]-at[0]-expected[i])<12);
    }
    sprout_free(d);
    puts("PASS: 60/120/240 BPM, doubles 85/62.5/40 ms");
}
static void onsets(void){
    int at[4];
    for(int shape=Steady;shape<=Double;shape++){
        DSP*d=fixture(Loop,0,shape);
        begin(d,7);run(d,2*Step,113);
        if(shape==Steady)assert(!memcmp(left,left+Step,Step*sizeof(float)));
        if(shape==Double){
            assert(hits(left+Step,Step,at)==2);
            assert(at[0]<48 && abs(at[1]-2400)<48);
        }
        if(shape==Late){
            assert(hits(left+Step,Step,at)==2);
            assert(abs(at[0]-1152)<48 && abs(at[1]-at[0]-Step/2)<12);
        }
        sprout_free(d);
    }
    puts("PASS: actual late onset, preserved natural double, no retriggering sustained tones");
}
// The old free Cook clock exposes 64 short display cells. A drum on
// the left and a syllable on the right must still move as one event.
static void free_cook(void){
    DSP*d=sprout_new();assert(d);
    float pos[16],vel[16],silent[Step]={0};
    for(int i=0;i<Length;i++){
        int j=i%Step;
        left[i]=0;
        right[i]=j<240?.30f*sinf(j*6.28318531f/48.f)*sinf(j*3.14159265f/240.f):0;
    }
    for(int j=0;j<16;j++){
        assert(sprout_add(d,right,silent,Step,48000,0));
        pos[j]=j/16.f;vel[j]=1;
    }
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,16,pos,vel) && sprout_timing(d,Length,1200));
    assert(sprout_speech(d,left,right,Length,48000));
    sprout_set(d,CookSource,2);sprout_prepare(d);
    int a[4],b[4];
    begin(d,7);run(d,Length,193);
    assert(sprout_get(d,CookHits)==16);
    assert(hits(left,Step,NULL)==1 && hits(right,Step,NULL)==1);
    assert(hits(left+Step,Step,a)==2 && hits(right+Step,Step,b)==2);
    for(int i=0;i<2;i++)assert(abs(a[i]-b[i])<24);
    assert(abs(a[1]-Step/2)<48);
    sprout_free(d);
    puts("PASS: free Cook drum and voice alignment across short display cells");
}
static void routes(void){
    DSP*a=fixture(Loop,1,Pulse),*b=fixture(Loop,2,Pulse);
    sprout_meter(b,(1<<24)|(7<<8)|21,0);sprout_pair(a,b);
    sprout_meter_link(a,0);
    for(int route=1;route<=3;route++){
        sprout_set(a,RouteMorph,route);
        begin(a,7);run(a,Length,127);
        SproutCursor x,y;
        assert(sprout_cursor(a,Length-1,&x) && sprout_cursor(b,Length-1,&y));
        assert(x.pulse==15 && y.pulse==1 && y.frame==x.frame);
        assert(hits(left+Step,Step,NULL)==(route&1?2:1));
        assert(hits(right+Step,Step,NULL)==(route&2?2:1));
        for(int i=4;i<=8;i+=4)assert(hits(right+Step*i,Step,NULL)==1);
        assert(hits(right+14*Step,Step,NULL)==1);
    }
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    puts("PASS: A/B/dual gesture routes, 7/8 groups over 4/4, independent downbeats");
}
static void extremes(void){
    DSP*d=fixture(Loop,0,Pulse);
    for(int k=7;k<=8;k++)for(int i=0;i<2;i++){
        sprout_set(d,0,i?2400:400);sprout_set(d,39,i?120:-120);
        sprout_set(d,4,100);sprout_set(d,40,i);
        begin(d,k);run(d,Length,509);memcpy(ref,left,sizeof ref);
        sprout_reset(d);run(d,Length,61);
        assert(!memcmp(ref,left,sizeof ref));
    }
    sprout_set(d,1,0);begin(d,8);run(d,Length,479);
    assert(hits(left,Length,NULL)==0);
    sprout_free(d);
    puts("PASS: 40/240 BPM, native and tape pitch, human timing, density zero, locked block invariance");
}
// A non-periodic stereo probe distinguishes a half-speed read head
// from a pitch-only shift, repeating old material, or a second dry layer.
enum { SlowStep=18000, HalfFrames=SlowStep*16 };
typedef struct {float l[HalfFrames],r[HalfFrames];} StereoTake;
static StereoTake dry,slow,repeat;
static DSP*half_source(int bpm,int lanes){
    int step=720000/bpm;
    assert(step<=SlowStep);
    DSP*d=sprout_new();assert(d);
    float l[SlowStep],r[SlowStep];
    for(int j=0;j<16;j++){
        for(int k=0;k<step;k++){
            int at=j*step+k;
            double phase=6.283185307179586*(at/109.+.37*sin(at*.0017));
            float gain=.12f+.048f*(j%5);
            l[k]=(lanes&1)?gain*cos(phase):0;
            r[k]=(lanes&2)?gain*sin(phase):0;
        }
        assert(sprout_add(d,l,r,step,48000,0));
    }
    sprout_set(d,0,bpm*10);sprout_set(d,1,100);sprout_set(d,2,0);
    sprout_set(d,5,100);sprout_set(d,6,1);sprout_set(d,8,308);
    sprout_set(d,11,0);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_set(d,42,8);sprout_set(d,FXMorphAmount,100);
    sprout_prepare(d);
    return d;
}
static void segment(DSP*d,StereoTake*t,int first,int end,int block){
    assert(first>=0 && end<=HalfFrames && block>0);
    for(int i=first;i<end;i+=block)
        sprout_run(d,end-i<block?end-i:block,t->l+i,t->r+i);
    for(int i=first;i<end;i++)assert(isfinite(t->l[i]) && isfinite(t->r[i]));
}
static void same_audio(StereoTake*a,StereoTake*b,int first,int end){
    size_t bytes=(end-first)*sizeof(float);
    assert(!memcmp(a->l+first,b->l+first,bytes));
    assert(!memcmp(a->r+first,b->r+first,bytes));
}
static void half_check(const float*x,const float*y,int first,int end,int selected){
    if(!selected){
        assert(!memcmp(x+first,y+first,(end-first)*sizeof(float)));
        return;
    }
    // At 100% the interior of each two-beat group must trace exactly
    // one dry beat, starting again from the current live beat on 1 and 3.
    double err=0,power=0;
    for(int i=first+480;i<end-480;i++){
        int n=i-first,j=first+n/2;
        double target=(n&1)?.5*(x[j]+x[j+1]):x[j];
        power+=target*target;
        err+=(target-y[i])*(target-y[i]);
    }
    assert(power>1 && err/power<.00001);
}
static void half_speed(void){
    int tempi[]={40,60,92,120,163,240};
    for(size_t k=0;k<sizeof tempi/sizeof *tempi;k++){
        int bpm=tempi[k];
        // At 92 and 163 BPM, rounding each sixteenth individually would
        // shift the second pickup. Calculate both group edges absolutely.
        int middle=(int)ceil(8*720000./bpm),n=(int)ceil(16*720000./bpm);
        DSP*d=half_source(bpm,RouteBoth);
        sprout_set(d,7,0);sprout_reset(d);segment(d,&dry,0,n,171);
        begin(d,8);segment(d,&slow,0,n,113);
        sprout_reset(d);segment(d,&repeat,0,n,521);
        same_audio(&slow,&repeat,0,n);
        half_check(dry.l,slow.l,0,middle,1);
        half_check(dry.r,slow.r,0,middle,1);
        half_check(dry.l,slow.l,middle,n,1);
        half_check(dry.r,slow.r,middle,n,1);
        SproutCursor cursor;
        assert(sprout_cursor(d,n-1,&cursor) && cursor.pulse==15);
        sprout_free(d);
    }
    puts("PASS: C9 stereo 0.5x pitch and speed, live re-entry on beats 1 and 3 at 40/60/92/120/163/240 BPM, Q and block invariance");
}
static void half_groups(void){
    DSP*d=half_source(120,RouteBoth);
    const int meters[]={(1<<24)|(7<<8)|21,(1<<24)|(6<<8)|9};
    const int edges[][4]={{0,4,8,14},{0,6,12,0}};
    for(int k=0;k<2;k++){
        sprout_meter(d,meters[k],0);
        int count=k?2:3,n=edges[k][count]*Step;
        sprout_set(d,7,0);sprout_reset(d);segment(d,&dry,0,n,131);
        begin(d,8);segment(d,&slow,0,n,191);
        for(int j=0;j<count;j++){
            int start=edges[k][j]*Step,end=edges[k][j+1]*Step;
            half_check(dry.l,slow.l,start,end,1);
            half_check(dry.r,slow.r,start,end,1);
        }
    }
    sprout_free(d);
    puts("PASS: C9 half-speed follows 7/8 (2+2+3) and 6/8 (3+3) group boundaries");
}
static void half_routes(void){
    DSP*a=half_source(120,RouteA),*b=half_source(120,RouteB);
    sprout_pair(a,b);
    int press=8*Step,release=14*Step+391;
    sprout_set(a,7,0);sprout_reset(a);segment(a,&dry,0,Length,131);
    for(int lane=RouteA;lane<=RouteBoth;lane++){
        sprout_set(a,RouteMorph,lane);
        sprout_set(a,7,0);sprout_reset(a);segment(a,&slow,0,press,511);
        sprout_set(a,7,2);segment(a,&slow,press,release,157);
        sprout_set(a,7,0);segment(a,&slow,release,Length,191);
        same_audio(&dry,&slow,0,press);
        half_check(dry.l,slow.l,press,release,lane&RouteA);
        half_check(dry.r,slow.r,press,release,lane&RouteB);
        same_audio(&dry,&slow,release+288,Length);
    }
    sprout_set(a,FXMorphAmount,0);begin(a,8);segment(a,&slow,0,Length,373);
    same_audio(&dry,&slow,0,Length);
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    puts("PASS: C9 isolated A/B/both, release mid-phrase follows live clock within 6 ms, amount zero stays dry");
}
int main(void){
    setbuf(stdout,NULL);
    for(int kind=Loop;kind<=Speech;kind++)performance(kind);
    timing();onsets();free_cook();routes();extremes();half_speed();half_groups();half_routes();
    return 0;
}
