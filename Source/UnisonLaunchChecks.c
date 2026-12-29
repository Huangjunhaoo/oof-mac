// Public stereo API, silent A/B faders, two different meter clocks.
// Calibration pulses identify the first hit (+,-), neighbour (-,+)
// and next measure (+,+), even if a counter reports the expected total.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { Step=6000, A=16, B=12, Window=384 };
static float l[Step*4*A],r[Step*4*A];
static DSP* lane(int steps){
    DSP*d=sprout_new();assert(d);
    static float drum[Step];
    for(int j=0;j<200;j++)drum[j]=.25f*(1-j/200.f);
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,steps);sprout_set(d,31,steps);
    for(int i=0;i<steps;i++)assert(sprout_add(d,drum,drum,Step,48000,0));
    int book[]={0,(4<<8)|1,(5<<8)|1};sprout_meter_book(d,book,3);
    sprout_prepare(d);sprout_track_gain(d,0);
    sprout_material_mix(d,100,0);sprout_set(d,FXDrum,100);
    return d;
}
static void publish(DSP*d,int first){
    Unison*u=sprout_unison_new(2);assert(u);
    float pos[960],neg[960];
    for(int i=0;i<960;i++){pos[i]=.22f*(1-i/960.f);neg[i]=-pos[i];}
    assert(sprout_unison_event(u,first/(2.*A)));
    assert(sprout_unison_part(u,0,pos,neg,960,48000,1));
    assert(sprout_unison_event(u,(first+1)/(2.*A)));
    assert(sprout_unison_part(u,0,neg,pos,960,48000,1));
    assert(sprout_unison_event(u,(first+A)/(2.*A)));
    assert(sprout_unison_part(u,0,pos,pos,960,48000,1));
    sprout_unison_publish(d,u);
}
static void render(DSP*d,int n,int size){
    assert(n>0 && n<=4*A*Step);
    for(int i=0;i<n;i+=size)sprout_run(d,n-i<size?n-i:size,l+i,r+i);
    for(int i=0;i<n;i++)assert(isfinite(l[i]) && isfinite(r[i]));
}
static void cursor(DSP*d,int frame,int bar,int score){
    SproutCursor c;
    assert(sprout_cursor(d,frame,&c));
    int tick=frame/Step;
    assert(c.tick==tick && c.frame==tick*Step && c.stepFrames==Step);
    assert(c.bar==bar && c.pulse==tick%bar && c.source==tick%bar);
    assert(c.nextBarFrame==(tick/bar+1)*bar*Step);
    assert(c.unisonStep==score);
    if(score>=0)assert(c.unisonBar==A);
}
static void silence(int n){
    for(int i=0;i<n;i++)assert(l[i]==0 && r[i]==0);
}
static void launch(int tick,int offset,int size,int first){
    DSP*d=lane(A),*b=lane(B);sprout_pair(d,b);sprout_reset(d);
    int at=tick*Step+offset;
    if(!offset)publish(d,first);
    render(d,at,size);
    assert(l[at-1]==0 && r[at-1]==0);
    if(offset)publish(d,first);
    sprout_unison_mode(d,0);
    int base=(at+A*Step-1)/(A*Step)*(A*Step);
    int hit=base+first*Step;
    if(hit>at){
        render(d,hit-at,size);silence(hit-at);
        assert(sprout_unison_hits(d)==0);
        if(first)cursor(d,hit-1,A,first-1);
        cursor(b,hit-1,B,-1);
    }
    render(d,Window,size);
    assert(!sprout_unison_waiting(d) && sprout_unison_hits(d)==1);
    assert(l[32]>0 && r[32]<0 && l[255]>.08f && r[255]<-.08f);
    cursor(d,base-1,A,-1);cursor(d,base,A,0);cursor(b,base,B,-1);
    cursor(d,hit,A,first);cursor(b,hit,B,-1);
    int next=base+(first+1)*Step;
    render(d,next-hit-Window,size);
    assert(sprout_unison_hits(d)==1);
    cursor(d,next-1,A,first);cursor(b,next-1,B,-1);
    render(d,Window,size);
    assert(sprout_unison_hits(d)==2 && l[128]<-.08f && r[128]>.08f);
    cursor(d,next,A,first+1);cursor(b,next,B,-1);
    // Neither foreign bar line nor ordinary control refresh may restart U.
    sprout_unison_mode(d,0);sprout_unison_mode(d,2);
    sprout_material_mix(d,70,0);sprout_set(d,FXDrum,85);
    int later=next+(A-1)*Step;
    render(d,later-next-Window,size);
    assert(sprout_unison_hits(d)==2);
    cursor(d,later-1,A,first+A-1);cursor(b,later-1,B,-1);
    render(d,Window,size);
    assert(sprout_unison_hits(d)==3 && l[128]>.04f && r[128]>.04f);
    cursor(d,later,A,first+A);cursor(b,later,B,-1);
    // The rest survives a loop wrap as well as an explicit restart.
    int wrap=base+2*A*Step;
    render(d,wrap-later-Window,size);
    if(first){
        render(d,first*Step,size);silence(first*Step);
        cursor(d,wrap,A,0);cursor(d,wrap+first*Step-1,A,first-1);
    }
    render(d,Window,size);
    assert(sprout_unison_hits(d)==4 && l[255]>.04f && r[255]<-.04f);
    int again=wrap+first*Step+Window;
    // Release and press again before a single callback can observe "off".
    sprout_unison_mode(d,-1);sprout_unison_mode(d,2);
    sprout_material_mix(d,100,0);sprout_set(d,FXDrum,100);
    int reentry=wrap+A*Step;
    render(d,reentry-again+first*Step,size);
    for(int i=192;i<reentry-again+first*Step;i++)assert(l[i]==0 && r[i]==0);
    assert(sprout_unison_hits(d)==4);
    render(d,Window,size);
    assert(sprout_unison_hits(d)==5 && l[255]>.08f && r[255]<-.08f);
    cursor(d,again-1,A,first);cursor(d,reentry-1,A,-1);cursor(d,reentry,A,0);
    SproutCursor cur;
    assert(sprout_cursor(d,again-1,&cur) && cur.unisonToken!=sprout_unison_token(d));
    assert(sprout_cursor(d,reentry,&cur) && cur.unisonToken==sprout_unison_token(d));
    sprout_pair(d,NULL);sprout_free(b);sprout_free(d);
}
static void compressed(void){
    DSP*d=lane(B);
    sprout_reset(d);
    Unison*u=sprout_unison_new(1);assert(u);
    assert(sprout_unison_event(u,1./32));
    assert(sprout_unison_event(u,31./32));
    sprout_unison_publish(d,u);sprout_unison_mode(d,0);
    render(d,Step,211);assert(sprout_unison_hits(d)==0);
    render(d,(B-2)*Step,71);assert(sprout_unison_hits(d)==1);
    render(d,Step,127);assert(sprout_unison_hits(d)==2);
    sprout_free(d);
}
// An uninterrupted original can span more kit attacks than all the
// short drum readers combined. They must never steal the voice or carry
// last-bar tails into the written pickup on the next lap.
static void sustained(int block,int newTempo){
    DSP*d=lane(A);
    static float voice[Step*2*A],drum[Step*3],zero[Step*2*A];
    for(int i=0;i<Step*2*A;i++)voice[i]=.22f;
    for(int i=0;i<Step*3;i++)drum[i]=.04f;
    Unison*u=sprout_unison_new(2);assert(u);
    for(int j=2;j<2*A;j++){
        assert(sprout_unison_event(u,j/(2.*A)));
        assert(sprout_unison_part(u,0,drum,zero,3*Step,48000,1));
        if(j==2)assert(sprout_unison_part(u,1,zero,voice,2*A*Step,48000,1));
    }
    sprout_unison_publish(d,u);sprout_set(d,FXVoice,100);
    sprout_unison_mode(d,2);sprout_reset(d);
    render(d,2*Step,block);silence(2*Step);
    render(d,(A-2)*Step,block);
    for(int i=32;i<(A-2)*Step;i++)assert(fabsf(r[i]-.22f*.79f)<1.e-6f);
    sprout_set(d,0,newTempo);
    int nextStep=7200000/newTempo;
    render(d,A*nextStep,block);
    for(int i=0;i<A*nextStep-576;i++)assert(fabsf(r[i]-.22f*.79f)<1.e-6f);
    for(int i=A*nextStep-575;i<A*nextStep;i++)assert(fabsf(r[i]-r[i-1])<.0006f);
    assert(sprout_unison_hits(d)==30);
    render(d,2*nextStep,block);silence(2*nextStep);
    render(d,Window,block);assert(l[120]>.01f && r[120]>.16f);
    sprout_free(d);
}
static void shiftMeter(void){
    DSP*d=lane(A);
    static float voice[Step*A];
    for(int i=0;i<Step*A;i++)voice[i]=.22f;
    Unison*u=sprout_unison_new(1);assert(u);
    assert(sprout_unison_event(u,.25));
    assert(sprout_unison_part(u,1,voice,voice,Step*A,48000,1));
    sprout_unison_publish(d,u);sprout_set(d,FXVoice,100);
    sprout_unison_mode(d,1);sprout_reset(d);
    render(d,6*Step,141);silence(4*Step);
    sprout_meter(d,(3<<8)|1,1);
    render(d,10*Step,251);
    for(int i=0;i<10*Step-576;i++)assert(fabsf(r[i]-.22f)<1.e-6f);
    render(d,3*Step,337);silence(3*Step);
    render(d,Step,337);assert(fabsf(l[100]-.22f)<1.e-6f);
    sprout_unison_mode(d,-1);sprout_unison_mode(d,1);
    render(d,11*Step,227);
    for(int i=192;i<11*Step;i++)assert(l[i]==0 && r[i]==0);
    render(d,Step,121);assert(fabsf(l[100]-.22f)<1.e-6f);
    sprout_free(d);
}
// Timing probes are impulses, including two strikes sharing the same
// legacy grid location. The callback must never dictate when they fire.
static void subdivision(int amount,int chunk,int tempo){
    DSP*d=lane(A);
    sprout_set(d,0,tempo);
    sprout_reset(d);
    Unison*u=sprout_unison_new(1);assert(u);
    float mark[96];for(int i=0;i<96;i++)mark[i]=.25f;
    double grid[]={0,1,3,4,5,5,6,7,7,10,14};
    double actual[]={0,4./3,8./3,4,4+2./3,4+4./3,6,6+2./3,6+4./3,10.28,13.63};
    double step=7200000./tempo;
    int total=(int)ceil(16*step),count=0,offset[11];
    assert(!sprout_unison_timing(u,0));
    for(int i=0;i<11;i++){
        assert(sprout_unison_event(u,grid[i]/16.));
        assert(!sprout_unison_timing(u,NAN));
        assert(!sprout_unison_timing(u,-.1));
        assert(sprout_unison_timing(u,actual[i]/16.));
        assert(sprout_unison_part(u,0,mark,mark,96,48000,1));
        offset[count++]=(int)lround(step*actual[i]);
    }
    sprout_unison_publish(d,u);sprout_unison_follow(d,amount);sprout_unison_mode(d,0);
    render(d,total,chunk);
    assert(sprout_unison_hits(d)==count);
    int found=0;
    for(int i=1;i<total;i++)if(l[i]>0 && l[i-1]==0){
        assert(found<count);assert(abs((i-1)-offset[found])<=1);found++;
    }
    assert(found==count);
    sprout_free(d);
}
static void fullTake(void){
    DSP*d=lane(A);
    sprout_set(d,0,2400);sprout_reset(d);
    Unison*u=sprout_unison_new(12);assert(u);
    float sample[96];for(int i=0;i<96;i++)sample[i]=.3f;
    for(int i=0;i<288;i++){
        assert(sprout_unison_event(u,fmin(191,round(i*2./3))/192.));
        assert(sprout_unison_timing(u,i/288.));
        if(i==0)assert(sprout_unison_part(u,0,sample,sample,96,48000,1));
        else assert(sprout_unison_reuse(u,0,0,1,1,0));
        assert(!sprout_unison_reuse(u,0,0,1,1,0));
    }
    sprout_unison_publish(d,u);sprout_unison_follow(d,100);sprout_unison_mode(d,0);
    for(int bar=0;bar<12;bar++){
        render(d,48000,173);
        for(int i=0;i<24;i++)assert(l[i*2000+24]>.05f);
        assert(sprout_unison_hits(d)==(bar+1)*24);
    }
    sprout_free(d);
    puts("PASS: all 288 sixteenth triplets at 240 BPM through a full twelve-second take with one shared stereo donor");
}
static void exactLaunch(int offset){
    DSP*d=lane(A);sprout_reset(d);render(d,offset,171);
    Unison*u=sprout_unison_new(1);
    float impulse[96];for(int i=0;i<96;i++)impulse[i]=.22f;
    for(int i=0;i<12;i++){
        assert(sprout_unison_event(u,round(i*4./3)/16.));
        assert(sprout_unison_timing(u,i/12.));
        assert(sprout_unison_part(u,0,impulse,impulse,96,48000,1));
    }
    sprout_unison_publish(d,u);sprout_unison_follow(d,100);sprout_unison_mode(d,0);
    render(d,A*Step-offset,179);silence(A*Step-offset);
    render(d,2*A*Step,179);
    assert(sprout_unison_hits(d)==24);
    for(int i=0;i<24;i++){
        int pos=i*8000;
        assert(l[pos+32]>.05f);
        SproutCursor point;
        assert(sprout_cursor(d,A*Step+pos+10,&point));
        assert(point.unisonStep==(pos/Step)%A && point.unisonFrame==A*Step+(pos/Step)*Step);
    }
    sprout_free(d);
}
static void conducted(void){
    DSP*d=lane(A),*b=lane(B);
    sprout_pair(d,b);sprout_meter_link(d,0);sprout_set(d,RouteUnison,RouteB);
    sprout_meter(b,(1<<24)|(6<<8)|9,0);
    sprout_reset(d);publish(d,0);render(d,3*Step,351);
    sprout_unison_mode(d,0);render(d,Step,129);sprout_unison_mode(d,-1);
    render(d,9*Step,271);silence(9*Step);assert(!sprout_unison_hits(d));
    sprout_unison_mode(d,0);
    render(d,11*Step,719);silence(11*Step);
    render(d,Step,143);
    SproutCursor c;assert(sprout_cursor(d,24*Step,&c) && c.pulse==8 && c.unisonStep==0 && c.unisonBar==B);
    assert(sprout_unison_hits(d)==1 && l[60]>.1f);
    // Changing the source to A+B waits for A. B stays on its own clock.
    sprout_set(d,RouteUnison,RouteBoth);
    render(d,7*Step,311);silence(7*Step);
    render(d,Step,147);assert(l[60]>.1f);
    cursor(d,32*Step,A,0);cursor(b,32*Step,B,-1);
    sprout_pair(d,NULL);sprout_free(b);
    sprout_meter_sequence(d,1|(2<<6),0);sprout_unison_mode(d,-1);
    sprout_reset(d);render(d,9*Step,173);sprout_unison_mode(d,0);
    render(d,7*Step,113);silence(7*Step);
    render(d,21*Step,353);
    assert(sprout_cursor(d,16*Step,&c) && c.unisonStep==0 && c.unisonBar==20);
    assert(sprout_cursor(d,36*Step,&c) && c.unisonStep==16 && c.unisonBar==A);
    assert(l[60]>.1f && l[20*Step+60]>.1f);
    sprout_free(d);
    puts("PASS: U cancellation, B-only 6/8 under A 4/4, live switch to A+B, 4/4 to 5/4 to 4/4");
}
static void overlay(void){
    static float dry[A*Step],probe[480],sil[480],print[2*A*Step];
    for(int route=1;route<=3;route++){
        DSP*d=lane(A);sprout_track_gain(d,100);
        DSP*b=lane(A);sprout_pair(d,b);
        if(route==RouteB){sprout_track_gain(d,0);sprout_track_gain(b,100);}
        sprout_set(d,RouteUnison,route);sprout_set(d,RouteEQ,RouteA);
        sprout_reset(d);render(d,A*Step,17);
        for(int i=0;i<A*Step;i++)dry[i]=l[i];
        assert(fabsf(dry[48])>.005f);
        for(int sign=-1;sign<=1;sign++){
            for(int i=0;i<480;i++)probe[i]=dry[i]*sign;
            Unison*u=sprout_unison_new(1);
            assert(sprout_unison_event(u,0));
            assert(sprout_unison_part(u,0,probe,probe,480,48000,1));
            assert(sprout_unison_event(u,.5));
            assert(sprout_unison_part(u,0,sil,probe,480,48000,1));
            sprout_unison_publish(d,u);sprout_unison_mode(d,0);
            sprout_reset(d);render(d,A*Step,211);
            assert(sprout_copy(d,print,A*Step)==A*Step);
            for(int i=0;i<A*Step;i++){
                assert(l[i]==print[i*2] && r[i]==print[i*2+1]);
                if(!sign)assert(l[i]==dry[i] && r[i]==dry[i]);
                else{
                    if(i>=480)assert(l[i]==0);
                    if(i>=480 && (i<A*Step/2 || i>=A*Step/2+480))assert(r[i]==0);
                }
            }
            double ratio=l[48]/dry[48];
            if(sign)assert(fabs(ratio-sign)<.00001);
            if(route==RouteBoth && sign)printf("U signed duplicate %d, dry ratio at 1 ms %.3f\n",sign,ratio);
        }
        sprout_pair(d,NULL);sprout_free(b);sprout_free(d);
    }
    puts("PASS: A/B/common isolates signed U strokes, preserves dry when no playable donor, split insert and export");
}
// A shared U belongs only to the shared deck. The nine routing
// combinations must survive split EQ and compression in the saved mix.
static void scratchWithUnison(void){
    static float a[3*Step],b[3*Step],plain[Step*A],other[Step*A],printout[Step*A*2];
    for(int i=0;i<3*Step;i++){
        float fade=.29f*expf(-i/4000.f);
        a[i]=fade*sinf(i*.063f);b[i]=fade*cosf(i*.063f);
    }
    for(int route=1;route<=3;route++){
        DSP*d=lane(A),*e=lane(A);
        sprout_pair(d,e);sprout_set(d,RouteEQ,RouteA);sprout_set(d,RouteGlue,RouteB);
        sprout_set(d,RouteUnison,route);
        sprout_set(d,42,9);sprout_set(d,FXMorphAmount,100);
        Unison*u=sprout_unison_new(1);
        assert(sprout_unison_event(u,2./16));
        assert(sprout_unison_part(u,0,a,b,3*Step,48000,1));
        sprout_unison_publish(d,u);sprout_unison_mode(d,0);sprout_reset(d);render(d,A*Step,229);
        memcpy(plain,l,A*Step*sizeof(float));memcpy(other,r,A*Step*sizeof(float));
        for(int fx=1;fx<=3;fx++){
            sprout_set(d,RouteMorph,fx);
            sprout_set(d,7,2);sprout_reset(d);render(d,A*Step,227);
            int changed=0;
            for(int i=0;i<A*Step;i++)if(fabsf(l[i]-plain[i])>.0001f || fabsf(r[i]-other[i])>.0001f)changed++;
            if(fx==3 || route==fx)assert(changed>200);
            else assert(!changed);
            assert(sprout_copy(d,printout,A*Step)==A*Step);
            for(int i=0;i<A*Step;i++)assert(l[i]==printout[i*2] && r[i]==printout[2*i+1]);
        }
        sprout_pair(d,NULL);sprout_free(e);sprout_free(d);
    }
    puts("PASS: all nine U and C10 assignments, isolated lanes and exact stereo export");
}
// Opposite stereo polarity on a sustained strike reveals both a missing
// attack and any additional dry hits from either of the two active decks.
static void strictFollow(void){
    enum { Bar=A*Step, Hit=4*Step, Next=Hit+Step/3, Tail=2*Step };
    static float pos[Tail],neg[Tail],printed[2*Bar],dry[Bar];
    for(int i=0;i<Tail;i++){pos[i]=.19f*expf(-i/5600.f);neg[i]=-pos[i];}
    for(int route=RouteA;route<=RouteBoth;route++){
        DSP*d=lane(A),*b=lane(A);
        sprout_pair(d,b);sprout_track_gain(d,100);sprout_track_gain(b,60);
        sprout_set(d,RouteUnison,route);sprout_set(d,RouteEQ,RouteB);sprout_set(d,RouteGlue,RouteA);
        sprout_reset(d);render(d,Bar,173);memcpy(dry,l,sizeof dry);
        for(int i=0;i<Bar;i+=Step)assert(dry[i+48]>.04f);
        Unison*u=sprout_unison_new(1);
        // First two triggers coincide. Keep only the louder strike. The
        // third is a separate hit despite sharing the same printed slot.
        assert(sprout_unison_event(u,.25));assert(sprout_unison_timing(u,.25));
        assert(sprout_unison_part(u,0,pos,neg,Tail,48000,.6f));
        assert(sprout_unison_event(u,.25));assert(sprout_unison_timing(u,.25));
        assert(sprout_unison_reuse(u,0,0,1,1,0));
        assert(sprout_unison_event(u,.25));assert(sprout_unison_timing(u,Next/(double)Bar));
        assert(sprout_unison_reuse(u,0,0,.4f,1,0));
        sprout_unison_publish(d,u);sprout_unison_follow(d,100);sprout_unison_mode(d,0);
        sprout_reset(d);render(d,Bar,331);silence(Hit);
        assert(sprout_unison_hits(d)==2);
        for(int i=Hit;i<Bar;i++){
            assert(l[i]==-r[i]);
            if(i>=Next+Tail)assert(l[i]==0);
        }
        assert(fabsf(l[Hit+32]-pos[32])<1.e-6f);
        assert(fabsf(l[Next+32]-pos[Step/3+32]-.4f*pos[32])<1.e-6f);
        assert(l[Hit+Step+48]>.04f);
        assert(sprout_copy(d,printed,Bar)==Bar);
        sprout_track_gain(d,0);sprout_track_gain(b,0);
        sprout_reset(d);render(d,Bar,133);
        for(int i=0;i<Bar;i++)assert(printed[2*i]==l[i] && printed[2*i+1]==r[i]);
        // The score is the same at all settings. No answer palette
        // means no answers. The decks must never leak through the rests.
        sprout_track_gain(d,100);sprout_track_gain(b,60);
        for(int amount=0;amount<=100;amount+=5){
            sprout_unison_follow(d,amount);sprout_reset(d);render(d,Hit+Step,83);
            silence(Hit);
            for(int i=Hit;i<Hit+Step;i++)assert(l[i]==printed[i*2] && r[i]==printed[i*2+1]);
        }
        sprout_material_mix(d,0,0);sprout_reset(d);render(d,Bar,79);
        assert(!memcmp(dry,l,sizeof dry));
        sprout_material_mix(d,100,0);sprout_set(d,FXDrum,0);sprout_reset(d);
        render(d,Bar,53);assert(!memcmp(dry,l,sizeof dry));
        sprout_set(d,FXDrum,100);sprout_unison_mode(d,1);sprout_reset(d);
        render(d,Bar,193);assert(!memcmp(dry,l,sizeof dry));
        sprout_unison_mode(d,-1);sprout_reset(d);render(d,Step+48,71);
        sprout_unison_mode(d,0);render(d,Bar-Step-48,187);
        assert(!memcmp(l,dry+Step+48,(Bar-Step-48)*sizeof(float)));
        render(d,2*Step,223);silence(2*Step);
        sprout_unison_mode(d,-1);render(d,Bar-2*Step,197);
        assert(!memcmp(l+192,dry+2*Step+192,(Bar-2*Step-192)*sizeof(float)));
        // No usable drum donor. Do not mute the background on a rest.
        u=sprout_unison_new(1);assert(sprout_unison_event(u,.25));
        assert(sprout_unison_part(u,1,pos,neg,Tail,48000,1));
        sprout_unison_publish(d,u);sprout_unison_mode(d,2);sprout_reset(d);
        render(d,Hit,211);assert(!memcmp(dry,l,Hit*sizeof(float)));
        sprout_pair(d,NULL);sprout_free(b);sprout_free(d);
    }
    puts("PASS: strict U suppresses both original decks, keeps real subdivisions, one attack per frame, tails, full-range rest protection, bypass, arm and release");
}
// A slightly late first attack is still the downbeat. The previous drum
// may decay under it, but its accompanying voice must stop at the wrap.
static void downbeatTail(int tempo,int delay,int written,int keep,int block){
    enum { Age=1440, Tail=12000, Head=480 };
    int step=7200000/tempo,bar=A*step,first=written*step+delay;
    DSP*d=lane(A);sprout_set(d,0,tempo);sprout_set(d,FXVoice,100);
    static float decay[Tail],voice[Tail],zero[Tail],attack[Head];
    for(int i=0;i<Tail;i++){decay[i]=.17f*(1.f-i/(float)Tail);voice[i]=.11f;}
    for(int i=0;i<Head;i++)attack[i]=-.08f;
    Unison*u=sprout_unison_new(1);assert(u);
    assert(sprout_unison_event(u,written/(double)A));
    assert(sprout_unison_timing(u,first/(double)bar));
    assert(sprout_unison_part(u,0,attack,zero,Head,48000,1));
    assert(sprout_unison_event(u,(A-1.)/A));
    assert(sprout_unison_timing(u,1.-Age/(double)bar));
    assert(sprout_unison_part(u,0,decay,zero,Tail,48000,1));
    assert(sprout_unison_part(u,1,zero,voice,Tail,48000,1));
    sprout_unison_publish(d,u);sprout_unison_mode(d,2);sprout_unison_follow(d,100);
    sprout_reset(d);render(d,bar+first+100,block);
    silence(first);
    assert(l[first+16]==attack[16] && l[bar-Age+16]==decay[16] && r[bar-Age+64]>.07f);
    assert(sprout_unison_hits(d)==3);
    for(int i=0;i<first+100;i++){
        assert(r[bar+i]==0);
        float carry=keep?decay[Age+i]:0;
        assert(fabsf(l[bar+i]-carry-l[i])<1.e-6f);
    }
    sprout_unison_mode(d,-1);render(d,Step,block);
    for(int i=192;i<Step;i++)assert(l[i]==0 && r[i]==0);
    assert(sprout_unison_hits(d)==3);
    sprout_free(d);
}
static void strictPalette(void){
    enum { Bar=A*Step, Hit=4*Step };
    DSP*d=lane(A);
    static float layer[3600],stroke[480],zero[480],voice[480],take[Bar*2];
    for(int i=0;i<3600;i++)layer[i]=.23f*sinf(.043f*i);
    for(int i=0;i<480;i++){stroke[i]=.23f*(1.f-i/480.f);voice[i]=.14f;}
    sprout_track_gain(d,100);sprout_material_style(d,0);
    assert(sprout_material(d,layer,3600,48000,8));sprout_material_spread(d,70);
    sprout_set(d,FXVoice,100);
    Unison*u=sprout_unison_new(1);assert(sprout_unison_event(u,.25));
    assert(sprout_unison_part(u,0,stroke,zero,480,48000,1));
    assert(sprout_unison_part(u,1,zero,voice,480,48000,1));
    sprout_unison_publish(d,u);sprout_unison_mode(d,2);sprout_unison_follow(d,100);
    sprout_reset(d);render(d,Bar,131);
    assert(sprout_material_hits(d)>0);silence(Hit);
    assert(fabsf(l[Hit+64]-stroke[64])<1.e-6f && fabsf(r[Hit+64]-.79f*voice[64])<1.e-6f);
    for(int i=Hit+480;i<Bar;i++)assert(!l[i] && !r[i]);
    sprout_material_mix(d,100,1);sprout_reset(d);render(d,Bar,233);
    assert(sprout_copy(d,take,Bar)==Bar);
    float peak=0;
    for(int i=Hit+480;i<Bar;i++){
        assert(take[i*2]==0 && take[i*2+1]==0);
        peak=fmaxf(peak,fabsf(l[i])+fabsf(r[i]));
    }
    assert(peak>.01f);sprout_free(d);
    puts("PASS: full U silences underlying palette in monitor and print, keeps U voice + drum, explicit palette solo remains monitor-only");
}
int main(void){
    setbuf(stdout,NULL);strictFollow();strictPalette();
    downbeatTail(1200,96,0,1,113);downbeatTail(2400,960,0,1,509);
    downbeatTail(1200,0,0,1,241);downbeatTail(1200,1800,0,0,127);
    downbeatTail(2400,0,1,0,91);downbeatTail(1200,0,2,0,193);
    puts("PASS: U last-stroke decay under 0/2/20 ms downbeats, clean rests, no extra hits, voice stops at wrap");
    conducted();overlay();scratchWithUnison();
    exactLaunch(768);exactLaunch(3989);exactLaunch(11999);
    puts("PASS: full U preserves triplet timing after arbitrary mid-beat presses, wraps and score cursor");
    fullTake();
    int levels[]={0,33,67,100};
    for(int i=0;i<4;i++){
        subdivision(levels[i],127,1200);subdivision(levels[i],511,1200);
        subdivision(levels[i],64,923);subdivision(levels[i],389,2037);
    }
    puts("PASS: U eighth/sixteenth triplets, same-slot doubles and loose attacks, sub-frame timing at four dial positions and three tempos");
    launch(4,0,127,2);launch(12,731,257,2);launch(A,173,91,4);
    launch(3*A-1,Step-17,97,2);launch(3*A,0,509,1);
    launch(4,0,127,0);launch(12,731,257,0);launch(3*A-1,Step-17,97,0);
    compressed();shiftMeter();
    puts("PASS: U preserves a connected phrase across 4/4 to 3/4, protects the restart rest and suppresses the old voice");
    sustained(193,1200);sustained(509,1600);
    puts("PASS: U original continuous over 30 drums, variable BPM, click-free loop into written rest");
    puts("PASS: U starts on score zero, keeps eighth and quarter rests, locks to bar starts, survives wraps and rapid restart with independent A/B");
    return 0;
}
