// Offline clock and audio checks. Two isolated 400 Hz probes at 120 BPM.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>

enum { step=6000, block=509 };
enum { half=60, threeQuarter=40, normal=30, fiveQuarter=24, oneAndHalf=20, twice=15 };
static float l[block],r[block];
static DSP *lane(int right){
    DSP *d=sprout_new();assert(d);
    float probe[step],silence[step]={0};
    for(int i=0;i<step;i++)probe[i]=.17f*sinf(i*(2.*3.141592653589793/120));
    for(int i=0;i<16;i++)assert(sprout_add(d,right?silence:probe,right?probe:silence,step,48000,0));
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,8,731);sprout_set(d,12,16);sprout_set(d,31,16);
    const int meters[]={0,(1<<24)|(5<<8)|5,(1<<24)|(7<<8)|21};
    sprout_meter_book(d,meters,3);
    sprout_prepare(d);
    return d;
}
static void start(DSP*a,DSP*b,int tempo,int left,int right){
    sprout_set(a,0,tempo);
    sprout_deck_ticks(a,left);sprout_deck_ticks(b,right);
    sprout_reset(a);
}
static SproutCursor point(DSP*d,int frame){
    SproutCursor p;
    assert(sprout_cursor(d,frame,&p));
    return p;
}
static void run(DSP*d,int frames){
    while(frames>0){
        int n=frames>block?block:frames;
        sprout_run(d,n,l,r);frames-=n;
        for(int j=0;j<n;j++)assert(isfinite(l[j]) && isfinite(r[j]));
    }
}
static void grid(DSP*d,int frame,int ticks){
    SproutCursor p=point(d,frame);
    const int framesPerTick=100; // 240 BPM at 48 kHz, 120 grid ticks per beat.
    int tick=frame/(framesPerTick*ticks);
    assert(p.tick==tick && p.gridTick==tick*ticks && p.ticks==ticks);
    assert(p.frame==tick*framesPerTick*ticks && p.pulse==tick%16);
    assert(p.stepFrames==framesPerTick*ticks && sprout_get(d,0)==2400);
}
static void audio(DSP*a,DSP*b,int tape,int left,int right){
    sprout_set(a,40,tape);
    start(a,b,1200,left,right);
    int up[2]={0};float prev[2]={0};
    for(int i=0;i<48000;i+=240){
        sprout_run(a,240,l,r);
        for(int j=0;j<240;j++){
            float x[2]={l[j],r[j]};
            for(int k=0;k<2;k++){
                if(prev[k]<=0 && x[k]>0)up[k]++;
                prev[k]=x[k];
            }
        }
    }
    printf("Pitch mode %d, crossings per second: A %d, B %d\n",tape,up[0],up[1]);fflush(stdout);
    assert(abs(up[0]-(tape?400*normal/left:400))<20 && abs(up[1]-(tape?400*normal/right:400))<28);
}
// Exercise the public hold API between irregular audio callbacks. Compare
// against a never-bent transport, including alternating 5/8 -> 7/8.
static void held_rates(DSP*a,DSP*b){
    const int rates[]={half,threeQuarter,normal,fiveQuarter,oneAndHalf,twice};
    sprout_meter_link(a,0);
    for(int mixed=0;mixed<=1;mixed++){
        if(mixed){
            sprout_meter_sequence(a,1|(2<<6),0);
            sprout_meter_sequence(b,1|(2<<6),0);
        }
        for(int i=0;i<6;i++)for(int j=0;j<6;j++){
            int home=rates[i],hold=rates[j];
            start(a,b,2400,home,home);
            run(a,9*home*100+17);
            sprout_deck_hold(b,hold);
            run(a,70000);
            const int end=9*home*100+17+70000;
            SproutCursor live=point(b,end-1);
            assert(live.ticks==hold && live.borrowed==(home!=hold));
            assert(point(a,end-1).ticks==home && !point(a,end-1).borrowed);
            sprout_deck_hold(b,0);
            run(a,12003);
            SproutCursor original=point(a,end+12002),back=point(b,end+12002);
            assert(!back.borrowed && back.ticks==home);
            assert(back.gridTick==original.gridTick && back.frame==original.frame);
            assert(back.pulse==original.pulse && back.bar==original.bar && back.position==original.position);
            assert(back.source==original.source);
        }
    }
    sprout_meter(a,0,0);sprout_meter(b,0,0);
    sprout_meter_link(a,1);
    start(a,b,1200,normal,normal);
    run(a,67000);
    sprout_deck_hold(a,threeQuarter);
    run(a,26000);
    sprout_deck_hold(a,twice);
    run(a,40000);
    assert(point(a,132999).ticks==twice);
    sprout_deck_hold(a,0);
    run(a,35000);
    SproutCursor x=point(a,167999),y=point(b,167999);
    assert(x.tick!=y.tick && y.tick==27 && x.pulse==y.pulse && x.gridTick==y.gridTick && x.frame==y.frame);
    sprout_deck_hold(a,half);
    sprout_reset(a);run(a,1);
    assert(point(a,0).ticks==normal && !point(a,0).borrowed);
    puts("PASS: 72 momentary pairs resume original position, 5/8+7/8, rapid retrigger and linked lane isolation");
}
int main(void){
    DSP*a=lane(0),*b=lane(1);
    sprout_pair(a,b);held_rates(a,b);sprout_meter_link(a,1);sprout_pitch_link(a,1);
    const int ticks[]={half,threeQuarter,normal,fiveQuarter,oneAndHalf,twice};
    const int count=sizeof ticks/sizeof *ticks;
    for(int i=0;i<count;i++)for(int j=0;j<count;j++){
        start(a,b,2400,ticks[i],ticks[j]);
        for(int frame=0;frame<=96000;frame+=100){
            run(a,frame?100:1);
            grid(a,frame,ticks[i]);grid(b,frame,ticks[j]);
        }
    }
    puts("PASS: all 36 linked-meter speed pairs, 240 BPM, independent cursors");
    start(a,b,1200,normal,normal);run(a,17000);
    sprout_deck_ticks(b,half);sprout_deck_ticks(a,twice);sprout_deck_ticks(a,normal);
    run(a,79000);
    SproutCursor before=point(b,95999);assert(before.pulse==15 && before.ticks==normal);
    run(a,1);
    SproutCursor after=point(b,96000);assert(!after.pulse && after.ticks==half);
    assert(point(a,96000).ticks==normal && !point(a,96000).pulse);
    run(a,96000);
    assert(point(b,192000).pulse==8 && point(a,192000).pulse==0);
    start(a,b,400,half,twice);run(a,576001);
    assert(point(a,576000).stepFrames==36000 && point(b,576000).stepFrames==9000);
    assert(sprout_saved_frames(a)==576000);
    puts("PASS: next-bar commit, cancellation, half-speed capture at 40 BPM");
    sprout_meter_link(a,0);
    start(a,b,923,threeQuarter,twice);
    int rendered=0;
    for(int n=0;n<=192;n++){
        int ideal=(int)ceil((7200000.*threeQuarter*n)/(923.*normal));
        run(a,ideal+2-rendered);rendered=ideal+2;
        SproutCursor p=point(a,rendered-1);
        assert(p.tick==n && llabs(p.frame-ideal)<=1);
        if(!(n%3)){
            SproutCursor q=point(b,rendered-1);
            assert(q.tick==n*8/3 && p.frame==q.frame && p.gridTick==q.gridTick);
        }
    }
    puts("PASS: 92.3 BPM, fractional frames at 3/4 and 2x with no accumulated drift");
    audio(a,b,0,half,twice);audio(a,b,1,half,twice);
    audio(a,b,0,normal,fiveQuarter);audio(a,b,1,normal,fiveQuarter);
    puts("PASS: independent audio with pitch hold and tape playback");
    sprout_meter_link(a,1);
    start(a,b,920,normal,fiveQuarter);
    int renderedSync=0;
    for(int cycle=1;cycle<=4;cycle++){
        int frame=(int)ceil(7200000.*16*4*cycle/920.);
        run(a,frame+1-renderedSync);renderedSync=frame+1;
        SproutCursor x=point(a,frame),y=point(b,frame);
        assert(x.bar==16 && y.bar==16 && !x.pulse && !y.pulse);
        assert(x.tick==64*cycle && y.tick==80*cycle);
        assert(x.gridTick==1920*cycle && y.gridTick==x.gridTick);
        assert(x.frame==frame && y.frame==frame);
        assert(point(a,frame-1).pulse==15 && point(b,frame-1).pulse==15);
    }
    puts("PASS: 92 BPM, 4/4, A 1x and B 1.25x realign exactly every four and five bars");
    start(a,b,1200,half,normal);
    run(a,3000);sprout_set(a,0,600);run(a,15001);
    assert(point(a,17999).pulse==0 && point(b,17999).pulse==1);
    assert(point(a,18000).pulse==1 && point(b,18000).pulse==2);
    assert(point(a,18000).gridTick==point(b,18000).gridTick);
    sprout_meter_link(a,0);
    sprout_meter(a,(4<<8)|1,0);sprout_meter(b,(1<<24)|(6<<8)|9,0);
    start(a,b,920,normal,threeQuarter);
    int renderedPair=0;
    for(int bar=1;bar<=8;bar++){
        int frame=(int)ceil(7200000.*16*bar/920.);
        run(a,frame+2-renderedPair);renderedPair=frame+2;
        SproutCursor x=point(a,frame+1),y=point(b,frame+1);
        assert(x.bar==16 && y.bar==12 && !x.pulse && !y.pulse && x.frame==y.frame);
        assert(x.tick==16*bar && y.tick==12*bar);
    }
    puts("PASS: 92 BPM, A 4/4 at 1x and B 6/8 at 3/4x, eight sample-aligned bar lines");
    sprout_meter_link(a,1);
    sprout_meter_sequence(a,1|(2<<6),0);sprout_meter_sequence(b,1|(2<<6),0);
    start(a,b,1200,threeQuarter,twice);
    run(a,30001);
    assert(point(b,30000).bar==14 && !point(b,30000).pulse);
    assert(point(a,30000).bar==10 && point(a,30000).pulse==3);
    run(a,42000);
    assert(point(b,72000).bar==10 && !point(b,72000).pulse);
    assert(point(a,72000).bar==10 && point(a,72000).pulse==9);
    run(a,8000);
    assert(point(a,80000).bar==14 && !point(a,80000).pulse);
    assert(point(b,80000).bar==10 && point(b,80000).pulse==2);
    puts("PASS: live tempo change and independent 5/8 + 7/8 downbeats under Link");
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
    return 0;
}

