// Independent phrase recorder playback through the public stereo API.
// No microphone, device, user files or music fixtures.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Step=6000,Bar=16*Step,Max=4*Bar };
static float l[Max],r[Max],a[Max],z[Max],old[Max],alt[Max],print[2*Max];
static DSP* fixture(void){
    DSP*d=sprout_new();assert(d);
    static float drum[Step];
    for(int j=0;j<200;j++)drum[j]=.25f*(1-j/200.f);
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,16);sprout_set(d,31,16);
    for(int i=0;i<16;i++)assert(sprout_add(d,drum,drum,Step,48000,0));
    int book[3]={0,(4<<8)|1,(5<<8)|1};
    sprout_meter_book(d,book,3);sprout_prepare(d);sprout_track_gain(d,0);
    return d;
}
static void render(DSP*d,int n,int size){
    for(int i=0;i<n;i+=size)sprout_run(d,n-i<size?n-i:size,l+i,r+i);
    for(int i=0;i<n;i++)assert(isfinite(l[i]) && isfinite(r[i]) && fabsf(l[i])<.991f && fabsf(r[i])<.991f);
}
static void calibration(void){
    memset(a,0,sizeof a);memset(z,0,sizeof z);
    // Isolated nonmusical pulses with different colors in the two channels.
    for(int j=0;j<24;j++)for(int k=0;k<3612;k++){
        int i=2*j*Step+300+k;
        float env=1-k/3612.f;
        a[i]=(.095f+.016f*(j%7))*env*cosf((.06f+.003f*j)*k);
        z[i]=(-.05f-.01f*(j%11))*env*cosf(.082f*k);
    }
}
static double power(const float*x,int n){
    double y=0;
    for(int i=0;i<n;i++)y+=x[i]*x[i];
    return y;
}
static void transport(void){
    DSP*d=fixture(),*b=fixture();
    sprout_pair(d,b);
    sprout_loop_controls(d,1,100,100,0,0);
    sprout_reset(d);render(d,2117,143);
    assert(!sprout_loop_pending(d) && !sprout_loop_phase(d));
    assert(sprout_loop_load(d,a,z,Bar,48000,1));
    memcpy(old,a,sizeof a);memcpy(alt,z,sizeof z);
    memset(a,0,sizeof a);memset(z,0,sizeof z);
    assert(sprout_loop_pending(d));
    render(d,Bar-2117,133);assert(!power(l,Bar-2117) && sprout_loop_pending(d));
    render(d,Bar,221);
    assert(!sprout_loop_pending(d));
    assert(!memcmp(old,l,Bar*sizeof(float)) && !memcmp(alt,r,Bar*sizeof(float)));
    assert(sprout_copy(d,print,Bar)==Bar);
    for(int i=0;i<Bar;i++)assert(l[i]==print[2*i] && r[i]==print[2*i+1]);
    render(d,Bar/2,59);assert(fabsf(sprout_loop_phase(d)-.5f)<1.e-5f);
    calibration();
    assert(sprout_loop_load(d,z,a,Bar,48000,1));
    assert(!sprout_loop_load(d,NULL,z,Bar,48000,1));
    assert(!sprout_loop_load(d,a,z,Bar,48000,0));
    assert(!sprout_loop_load(d,a,z,Bar,48000,17));
    assert(!sprout_loop_load(d,a,z,Bar,INFINITY,1));
    assert(!sprout_loop_load(d,a,z,Bar+2,8000,1));
    a[0]=NAN;assert(!sprout_loop_load(d,a,z,Bar,48000,1));a[0]=0;
    render(d,Bar/2,114);
    assert(!memcmp(old+Bar/2,l,Bar/2*sizeof(float)) && sprout_loop_pending(d));
    render(d,Bar,129);
    assert(!memcmp(z,l,Bar*sizeof(float)) && !memcmp(a,r,Bar*sizeof(float)));
    sprout_loop_controls(d,0,100,100,0,0);
    render(d,Step,209);
    assert(!power(l+150,Step-150) && !sprout_loop_phase(d));
    sprout_loop_controls(d,1,100,100,0,0);
    assert(sprout_loop_pending(d));
    render(d,Bar-Step,148);assert(!power(l,Bar-Step));
    render(d,Step,44);assert(!memcmp(z,l,Step*sizeof(float)));
    sprout_loop_clear(d);render(d,Bar,80);
    assert(!power(l+150,Bar-150) && !sprout_loop_pending(d));
    sprout_pair(d,NULL);sprout_free(b);sprout_free(d);
    puts("PASS: next-one scheduling, stop/restart, copied stereo, fader independence and stereo take");
}
static void recording_join(void){
    DSP*d=fixture();
    static float left[Bar],right[Bar];
    int raw[]={720,22848,49248},adjusted[]={202,23677,48349};
    for(int i=0;i<3;i++){left[raw[i]]=.25f;right[raw[i]]=-.25f;}
    left[72000]=.08f;
    const int invalid[]={202,100,48349};
    assert(!sprout_loop_load_timed(d,left,right,Bar,48000,1,1,raw,invalid,3,0));
    assert(!sprout_loop_load_timed(d,left,right,Bar,48000,1,1,NULL,NULL,2,0));
    assert(!sprout_loop_load_timed(d,left,right,Bar,48000,1,1,raw,adjusted,3,12001));
    sprout_reset(d);
    sprout_loop_controls(d,0,100,100,0,0);
    // A late click arrives 80 ms into the first bar, after A's queued one.
    const int late=3840;
    render(d,Bar+late,256);
    assert(sprout_loop_load_timed(d,left,right,Bar,48000,1,1,raw,adjusted,3,9600));
    // The callback can see the take while Swift completes its own state.
    render(d,128,128);
    sprout_loop_controls(d,1,100,100,0,0);
    render(d,Bar-late-128,91);
    assert(!sprout_loop_pending(d) && power(l,500)>.04);
    int offset=late+128;
    for(int i=1;i<3;i++)assert(l[adjusted[i]-offset]==.25f && r[adjusted[i]-offset]==-.25f);
    assert(l[72000-offset]==.08f);
    render(d,Bar,137);
    for(int i=0;i<3;i++){
        assert(left[raw[i]]==.25f && right[raw[i]]==-.25f);
        assert(!l[raw[i]] && !r[raw[i]]);
        assert(l[adjusted[i]]==.25f && r[adjusted[i]]==-.25f);
    }
    assert(l[72000]==.08f && !sprout_loop_pending(d));
    assert(sprout_copy(d,print,Bar)==Bar && print[adjusted[1]*2]==.25f);
    // A late release with intentional opening silence joins at phase,
    // without moving that pickup or manufacturing an extra downbeat.
    left[720]=right[720]=0;
    sprout_loop_controls(d,0,100,100,0,0);
    render(d,late,128);
    assert(sprout_loop_load_timed(d,left,right,Bar,48000,1,1,raw+1,adjusted+1,2,9600));
    sprout_loop_controls(d,1,100,100,0,0);
    render(d,Bar-late,255);
    assert(!power(l,adjusted[1]-late) && l[adjusted[1]-late]==.25f);
    // A deliberate mid-bar finish still starts on the very next one.
    sprout_loop_controls(d,0,100,100,0,0);
    render(d,Bar/2,137);
    assert(sprout_loop_load_timed(d,left,right,Bar,48000,1,1,raw+1,adjusted+1,2,9600));
    sprout_loop_controls(d,1,100,100,0,0);
    render(d,Bar/2,71);
    assert(sprout_loop_pending(d) && !power(l,Bar/2));
    render(d,Bar,141);
    assert(!sprout_loop_pending(d) && l[adjusted[1]]==.25f);
    sprout_free(d);
    puts("PASS: late stop joins now, first transient retained, no extra bar, later notes on grid, rests and stereo export preserved");
}
static void mixed_join(void){
    // Late by more than a sixteenth, with a fractional step and a 4+5
    // pattern. Keep the adjacent five-beat measure in the same cycle.
    DSP*d=fixture();
    sprout_set(d,0,1630);sprout_meter_sequence(d,1|(2<<6),0);
    sprout_loop_controls(d,0,100,100,0,0);
    sprout_reset(d);
    const int cycle=(int)ceil(36*720000./163.);
    const int next=(int)ceil(52*720000./163.);
    const int late=5500;
    render(d,cycle+late,157);
    assert(sprout_loop_load_timed(d,a,z,36*Step,48000,2,1,NULL,NULL,0,7200));
    sprout_loop_controls(d,1,100,100,0,0);
    render(d,next-cycle-late,113);
    assert(!sprout_loop_pending(d) && power(l,4000)>0);
    assert(fabs(sprout_loop_phase(d)-4./9)<.00002);
    int end=(int)ceil(72*720000./163.);
    render(d,end-next,253);
    assert(fabs(sprout_loop_phase(d)-1.)<.00002);
    render(d,512,32);
    assert(sprout_loop_phase(d)<.01 && power(l,512)>0);
    sprout_free(d);
    puts("PASS: 163 BPM late entry after a sixteenth retains the 4+5 downbeat and returns to bar 1");
}
static void levels(void){
    DSP*d=fixture();
    for(int i=0;i<Bar;i++){old[i]=.0625f;alt[i]=-.03125f;}
    assert(sprout_loop_load_gain(d,old,alt,Bar,48000,1,2.f));
    assert(!sprout_loop_load_gain(d,old,alt,Bar,48000,1,NAN));
    assert(!sprout_loop_load_gain(d,old,alt,Bar,48000,1,.049f));
    float faint[128]={.005f,-.005f},loud[128]={.20f,-.20f};
    assert(!sprout_loop_load_gain(d,faint,faint,128,48000,1,100.1f));
    assert(!sprout_loop_load_gain(d,faint,loud,128,48000,1,50.f));
    DSP*probe=fixture();
    assert(sprout_loop_load_gain(probe,faint,faint,128,48000,1,100.f));
    sprout_free(probe);
    sprout_loop_mix_controls(d,1,80,25,100,0,0);
    sprout_reset(d);
    // Both volume controls scale the same stereo head. Fading either out
    // must leave the cursor running, even if the two faders are near zero.
    int mix[]={80,80,80,1,0,100,100,46},volume[]={25,0,100,10,100,100,200,180};
    float previous=.025f;
    for(int k=0;k<8;k++){
        sprout_loop_mix_controls(d,1,mix[k],volume[k],100,0,0);
        render(d,Step,71+17*k);
        assert(!sprout_loop_pending(d));
        assert(fabsf(sprout_loop_phase(d)-(k+1)/16.f)<1.e-6f);
        for(int i=0;i<Step;i++){
            assert(fabsf(l[i]-previous)<.0013f && r[i]==-.5f*l[i]);
            previous=l[i];
        }
        float expected=.125f*mix[k]*volume[k]/10000.f;
        assert(fabsf(previous-expected)<1.e-7f);
    }
    for(int i=0;i<Bar;i++)assert(old[i]==.0625f && alt[i]==-.03125f);
    sprout_free(d);
    puts("PASS: smooth stereo phrase volume times Quick Cook, silent cursor continuity, precise low gains and dry source isolation");
}
static void edits(void){
    DSP*d=fixture();
    assert(sprout_loop_load(d,a,z,Bar,48000,1));
    double dry=power(a,Bar);
    sprout_loop_controls(d,1,100,40,0,0);
    sprout_reset(d);render(d,Bar,71);
    assert(power(l,Bar)>0 && power(l,Bar)<dry*.94);
    sprout_loop_controls(d,1,100,0,100,100);
    sprout_reset(d);render(d,Bar,124);
    assert(!power(l,Bar) && !power(r,Bar));
    sprout_loop_controls(d,1,100,100,100,0);
    sprout_reset(d);render(d,Bar,103);
    assert(power(l,Bar)>0 && memcmp(l,a,Bar*sizeof(float)));
    sprout_loop_controls(d,1,100,75,60,92);
    sprout_reset(d);render(d,Bar*2,142);
    assert(!memcmp(l,l+Bar,Bar*sizeof(float)) && !memcmp(r,r+Bar,Bar*sizeof(float)));
    memcpy(old,l,2*Bar*sizeof(float));memcpy(alt,r,2*Bar*sizeof(float));
    sprout_reset(d);render(d,Bar*2,317);
    assert(!memcmp(l,old,2*Bar*sizeof(float)) && !memcmp(r,alt,2*Bar*sizeof(float)));
    sprout_set(d,6,0);
    sprout_loop_controls(d,1,100,100,0,100);
    sprout_reset(d);render(d,4*Bar,211);
    assert(!memcmp(a,l,Bar*sizeof(float)));
    for(int k=1;k<4;k++)assert(memcmp(l+(k-1)*Bar,l+k*Bar,Bar*sizeof(float)));
    sprout_free(d);
    puts("PASS: density, shuffle, four evolving bars and reproducible Q edits across buffer sizes");
}
static void sustain(void){
    DSP*d=fixture();
    // A constant calibration level exposes any single-frame gate clicks.
    for(int i=0;i<Bar;i++)old[i]=.125f;
    assert(sprout_loop_load(d,old,old,Bar,48000,1));
    sprout_loop_controls(d,1,100,35,0,0);
    sprout_reset(d);render(d,2*Bar,113);
    int rests=0;
    for(int i=1;i<2*Bar;i++){
        if(l[i]==0)rests++;
        assert(fabsf(l[i]-l[i-1])<.002f);
    }
    assert(rests>5000 && l[Bar+200]==.125f);
    sprout_free(d);
    puts("PASS: sustain fades out and re-enters smoothly after density cuts");
}
// Two calibration bursts in a 1:9 pair of slots. The stronger is protected,
// so full shuffle must transplant it into the other, unequal slot. The left
// and right test frequencies are independent and tied to recorded seconds.
static void original_speed(void){
    DSP*d=fixture();
    int rates[]={48000,44100,96000},tempos[]={1200,400,2400};
    const double tau=6.283185307179586;
    for(int f=0;f<3;f++)for(int donor=0;donor<2;donor++){
        int sr=rates[f],n=2*sr,bin=(int)round(sr*.002),edge=100*bin;
        memset(old,0,sizeof old);memset(alt,0,sizeof alt);
        for(int j=0;j<2;j++){
            int begin=(j?edge:0)+bin,end=(j?n:edge)-40*bin;
            for(int i=begin;i<end;i++){
                double t=(i-begin)/(double)sr;
                old[i]=(j==donor?.21:.04)*cos(tau*(j==donor?997:401)*t);
                alt[i]=(j==donor?.18:.03)*cos(tau*(j==donor?1451:641)*t);
            }
        }
        assert(sprout_loop_load(d,old,alt,n,sr,1));
        for(int k=0;k<3;k++){
            int frames=Bar*1200/tempos[k],slot=(int)lround((double)frames*edge/n);
            int destination=donor?0:slot,origin=donor?slot:0;
            sprout_set(d,0,tempos[k]);sprout_loop_controls(d,1,100,100,100,0);
            sprout_reset(d);render(d,frames,137);
            for(int i=257;i<4200;i++){
                int at=destination+i;
                double t=i/48000.-bin/(double)sr;
                // 96 kHz also uses the engine's normal anti-alias filter.
                double tolerance=sr>48000?.0045:.0011;
                assert(fabs(l[at]-.21*cos(tau*997*t))<tolerance);
                assert(fabs(r[at]-.18*cos(tau*1451*t))<tolerance);
                assert(l[at]==l[origin+i] && r[at]==r[origin+i]);
                if(sr==48000){
                    assert(l[at]==old[(donor?edge:0)+i]);
                    assert(r[at]==alt[(donor?edge:0)+i]);
                }
            }
            if(!donor){
                // Neither a stretched tail nor a retrigger may fill a rest.
                int rest=destination+Step*2;
                assert(power(l+rest,frames-rest)==0 && power(r+rest,frames-rest)==0);
            }else{
                // A long donor releases into its next original downbeat.
                assert(fabs(l[slot-1])<.0001 && fabs(r[slot-1])<.0001);
            }
        }
        if(!donor){
            // Q locks the fourth answer. A short quote remains a single
            // natural-speed utterance even at maximum evolution.
            sprout_set(d,0,1200);sprout_set_performance(d,731);
            sprout_loop_controls(d,1,100,100,0,100);
            sprout_reset(d);render(d,2*Bar,251);
            int slot=(int)lround((double)Bar*edge/n),rest=slot+Step*2;
            assert(!memcmp(l,l+Bar,Bar*sizeof(float)) && !memcmp(r,r+Bar,Bar*sizeof(float)));
            assert(power(l+slot,Step)>.1 && !power(l+rest,Bar-rest) && !power(r+rest,Bar-rest));
        }
    }
    sprout_free(d);
    puts("PASS: 1:9 and 9:1 quotes retain two reference frequencies at 44.1/48/96 kHz and 40/120/240 BPM");
}
static void continuous(void){
    DSP*d=fixture();
    for(int i=0;i<Bar;i++){
        old[i]=.1f*cosf(i*.135f);
        alt[i]=.12f*cosf(i*.073f);
    }
    assert(sprout_loop_load(d,old,alt,Bar,48000,1));
    sprout_loop_controls(d,1,100,100,100,100);
    sprout_reset(d);render(d,Bar/4,83);
    assert(!memcmp(l,old,Bar/4*sizeof(float)) && !memcmp(r,alt,Bar/4*sizeof(float)));
    sprout_set(d,0,960);render(d,Bar,91);
    assert(!memcmp(l,old+Bar/4,Bar/2*sizeof(float)));
    assert(!memcmp(r,alt+Bar/4,Bar/2*sizeof(float)));
    assert(!power(l+3*Bar/4,Step) && !power(r+3*Bar/4,Step));
    sprout_free(d);
    puts("PASS: mid-note tempo change keeps both continuous read heads and leaves room before the next one");
}
static void meter(void){
    DSP*d=fixture();
    sprout_loop_controls(d,1,100,100,0,0);
    int cycle=Step*36;
    assert(sprout_loop_load(d,a,z,cycle,48000,2));
    sprout_meter_sequence(d,1|(2<<6),0);
    sprout_reset(d);render(d,Bar,319);
    assert(!memcmp(l,a,Bar*sizeof(float)));
    assert(fabs(sprout_loop_phase(d)-4./9)<1.e-6);
    render(d,cycle-Bar,191);
    assert(!memcmp(l,a+Bar,(cycle-Bar)*sizeof(float)));
    assert(sprout_saved_frames(d)==cycle);
    render(d,Bar/2,193);
    sprout_set(d,0,960);render(d,7500*8,299);
    assert(fabs(sprout_loop_phase(d)-4./9)<1.e-5);
    assert(power(l,7500*8)>.01);
    sprout_meter(d,(3<<8)|1,1);
    render(d,7500*20,299);
    render(d,7500*12,37);
    assert(power(l,7500*12)>.01);
    // Very short and high-rate files must remain bounded at extreme ratios.
    assert(sprout_loop_load(d,a,a,16,384000,16));
    sprout_reset(d);render(d,Step,113);
    sprout_free(d);
    puts("PASS: 4+5 changing meter, tempo change, cycle progress, extreme time ratios");
}
static void unison_gate(void){
    // A non-repeating probe makes a restarted or frozen read head obvious.
    for(int i=0;i<Bar;i++){
        old[i]=.08f+.04f*i/Bar;
        alt[i]=-.09f+.03f*i/Bar;
    }
    for(int route=RouteA;route<=RouteBoth;route++){
        DSP*d=fixture(),*b=fixture();
        sprout_pair(d,b);
        sprout_set(d,RouteUnison,route);
        if(route!=RouteB)sprout_set(d,RouteEQ,RouteA);
        sprout_material_mix(d,100,0);
        assert(sprout_loop_load(d,old,alt,Bar,48000,1));
        sprout_loop_controls(d,1,100,100,0,0);
        sprout_unison_mode(d,0);
        sprout_reset(d);
        // With no playable U take, the current phrase remains audible.
        render(d,Step,215);
        assert(!memcmp(old,l,Step*sizeof(float)));
        Unison*u=sprout_unison_new(1);
        assert(u && sprout_unison_event(u,.5));
        assert(sprout_unison_part(u,0,a,a,Step,48000,1));
        sprout_unison_publish(d,u);
        render(d,Bar-Step,129);
        assert(!memcmp(old+Step,l,(Bar-Step)*sizeof(float)));
        render(d,Bar,213);
        assert(l[0]==old[Bar-1] && r[0]==alt[Bar-1]);
        assert(!power(l+192,Bar/2-192) && !power(r+192,Bar/2-192));
        assert(power(l+Bar/2,Step)>.01 && sprout_unison_hits(d)==1);
        assert(!power(l+Bar/2+Step,Bar/2-Step));
        assert(sprout_copy(d,print,Bar)==Bar);
        for(int i=0;i<Bar;i++)assert(l[i]==print[i*2] && r[i]==print[i*2+1]);
        // A momentary release must pick up the correct sample mid-bar.
        render(d,Step*3,37);
        assert(!power(l,Step*3) && !power(r,Step*3));
        assert(fabsf(sprout_loop_phase(d)-3.f/16)<.00001f);
        sprout_unison_mode(d,-1);render(d,Step,71);
        assert(l[0]==0 && r[0]==0);
        assert(!memcmp(l+192,old+Step*3+192,(Step-192)*sizeof(float)));
        assert(!memcmp(r+192,alt+Step*3+192,(Step-192)*sizeof(float)));
        // Repeated cancelled arms cannot mute or shift the running loop.
        float prior=l[Step-1];
        for(int j=0;j<4;j++){
            sprout_unison_mode(d,j%2?-1:0);render(d,47,13);
            assert(fabsf(l[0]-prior)<.000001f);
            assert(!memcmp(l,old+4*Step+47*j,47*sizeof(float)));
            prior=l[46];
        }
        sprout_pair(d,NULL);sprout_free(b);
        if(route==RouteB){
            sprout_unison_mode(d,0);
            sprout_reset(d);render(d,Step,53);
            assert(!memcmp(l,old,Step*sizeof(float)));
        }
        sprout_free(d);
    }
    puts("PASS: U A/B/both mute the phrase before printing, preserve its clock, bridge rapid switches and ignore absent donors");
}
static void routing(void){
    unison_gate();
    DSP*d=fixture();
    assert(sprout_loop_load(d,a,z,Bar,48000,1));
    sprout_loop_controls(d,1,100,100,0,0);
    sprout_set(d,RouteEQ,RouteA);
    sprout_reset(d);render(d,Bar,109);
    assert(!memcmp(l,a,Bar*sizeof(float)));
    Unison*u=sprout_unison_new(1);
    assert(u && sprout_unison_event(u,.5));
    assert(sprout_unison_part(u,0,a,a,Step,48000,1));
    sprout_unison_publish(d,u);sprout_unison_mode(d,0);
    sprout_material_mix(d,100,0);
    sprout_reset(d);render(d,Bar,85);
    assert(!power(l,Bar/2) && !power(r,Bar/2));
    assert(sprout_unison_hits(d)==1 && power(l+Bar/2,Step)>.01);
    sprout_unison_mode(d,-1);
    assert(sprout_material(d,a,Step,48000,8));
    sprout_material_mix(d,100,1);
    sprout_reset(d);render(d,Bar,87);
    assert(sprout_copy(d,print,Bar)==Bar);
    double difference=0;
    for(int i=Step;i<Bar;i++)difference+=fabsf(l[i]-print[2*i]);
    assert(difference>1);
    sprout_set(d,13,1);sprout_reset(d);render(d,Bar,97);
    assert(!power(l,Bar) && !power(r,Bar));
    sprout_free(d);
    puts("PASS: U replacement, split FX, dry comparison, solo monitor and full export");
}
// A changing short/long phrase with deliberately sub-bin triplet attacks
// over a continuous stereo bed. The shuffle can exchange the attacks, but
// it must not add rests, lose an attack or substitute the donor's timing.
static void connected_edits(int mode){
    DSP*d=fixture();
    int hit[24],land[24];
    const int stride[]={4000,4000,8000,4000,4000};
    int total=0,changed=0,missed=0,extra=0;
    memset(old,0,sizeof old);
    for(int i=0;i<Bar;i++)alt[i]=mode==2?.08f*cosf(.03f*i):.08f;
    for(int j=0;j<20;j++){
        land[j]=total+((j%5)?320:256);
        hit[j]=land[j]+(j*169+141)%490;
        if(mode==1 && j==0)land[j]=hit[j]=0;
        old[hit[j]]=.22f+.009f*j;
        total+=stride[j%5];
    }
    assert(total==Bar);
    assert(sprout_loop_load_timed(d,old,alt,Bar,48000,1,1,hit,land,20,0));
    sprout_loop_controls(d,1,100,100,100,100);
    sprout_set(d,6,0);sprout_reset(d);render(d,4*Bar,83);
    float low=1,step=0;
    for(int i=0;i<4*Bar;i++){
        low=fminf(low,r[i]);
        if(i)step=fmaxf(step,fabsf(r[i]-r[i-1]));
        if(l[i]>.15f)extra++;
    }
    for(int k=0;k<4;k++)for(int j=0;j<20;j++){
        float pulse=l[k*Bar+land[j]];
        if(pulse<.15f)missed++;
        else{extra--;if(pulse!=old[hit[j]])changed++;}
    }
    printf("Connected edits: missing %d, extra %d, changed %d, minimum %.5f, max step %.5f\n",missed,extra,changed,low,step);
    fflush(stdout);
    assert(missed==0 && extra==0 && changed>10);
    if(mode==2)assert(step<.01f);
    else assert(low>.0799f && step<.0001f);
    memcpy(a,l,sizeof a);memcpy(z,r,sizeof z);
    sprout_reset(d);render(d,4*Bar,227);
    assert(!memcmp(a,l,sizeof a) && !memcmp(z,r,sizeof z));
    sprout_free(d);calibration();
    puts("PASS: maximum phrase edits land all 80 attacks without gaps or extra triggers, independent of callback size");
}
// Eight bursts encode their source slice in the left channel and their
// sample offset in the right. Derive the expected highlight from audible
// PCM, independently of the code that chooses or publishes a donor.
static void cursor_edits(int shuffle,int evolution){
    enum { Cell=Bar/8, Probe=2013, Cells=32 };
    DSP*d=fixture();
    memset(old,0,sizeof old);memset(alt,0,sizeof alt);
    for(int j=0;j<8;j++)for(int k=96;k<4100;k++){
        old[j*Cell+k]=.125f+j/32.f;
        alt[j*Cell+k]=-.0625f-k/65536.f;
    }
    sprout_set(d,6,0);
    sprout_loop_controls(d,1,100,100,shuffle,evolution);
    assert(sprout_loop_load(d,old,alt,Bar,48000,1));
    SproutLoopCursor c,reference[Cells];
    for(int pass=0;pass<2;pass++){
        sprout_reset(d);
        assert(!sprout_loop_cursor(d,-1,&c));
        int now=0,jumps=0,prior=-1,changed=0;
        for(int j=0;j<Cells;j+=2){
            int end=(j+1)*Cell+Probe+1;
            render(d,end-now,pass?509:73);
            // The latest frame is in the second burst. Looking back at
            // the first must still show its own slice and play position.
            SproutLoopCursor latest;
            assert(sprout_loop_cursor(d,-1,&latest) && latest.active);
            for(int k=j;k<=j+1;k++){
                int frame=k*Cell+Probe,at=frame-now;
                int donor=(int)lroundf((l[at]-.125f)*32);
                assert(donor>=0 && donor<8);
                int src=donor*Cell+Probe;
                assert(l[at]==old[src] && r[at]==alt[src]);
                assert(sprout_loop_cursor(d,frame,&c) && c.active);
                assert(fabsf(c.start*Bar-donor*Cell)<.1f);
                assert(fabsf(c.end*Bar-(donor+1)*Cell)<.1f);
                assert(fabsf(c.position*Bar-src)<.1f);
                assert(fabsf(c.phase*Bar-frame%Bar)<1.1f);
                if(k==j+1)assert(latest.start==c.start && latest.end==c.end &&
                                 latest.position==c.position && latest.phase==c.phase);
                if(!pass)reference[k]=c;
                else assert(c.start==reference[k].start && c.end==reference[k].end &&
                            c.position==reference[k].position && c.phase==reference[k].phase);
                if(donor!=k%8)changed++;
                if(k%8 && donor!=prior+1)jumps++;
                prior=donor;
            }
            now=end;
        }
        assert(jumps>0 && changed>0);
        if(!pass)printf("PASS: phrase %s cursor follows stereo PCM over %d displaced notes and %d jumps, phase stays linear\n",
                        shuffle?"shuffle":"evolution",changed,jumps);
    }
    sprout_reset(d);assert(!sprout_loop_cursor(d,Probe,&c));
    sprout_loop_controls(d,1,100,0,shuffle,evolution);
    render(d,Cell+Probe+1,131);
    assert(!power(l,Cell+Probe+1) && !power(r,Cell+Probe+1));
    assert(sprout_loop_cursor(d,-1,&c) && !c.active);
    assert(fabsf(c.phase*Bar-(Cell+Probe))<1.1f);
    sprout_loop_controls(d,0,100,100,0,0);render(d,512,73);
    assert(!sprout_loop_cursor(d,-1,&c));
    sprout_loop_controls(d,1,100,100,0,0);render(d,512,83);
    assert(sprout_loop_pending(d) && !sprout_loop_cursor(d,-1,&c));
    sprout_free(d);
}
// Place a 250 ms donor at the beginning of a much longer cell. The
// transport keeps moving when its reader runs out of source material.
static void cursor_tail(void){
    DSP*d=fixture();
    memset(old,0,sizeof old);
    for(int i=96;i<3200;i++){old[i]=.25f;old[2*Step+i]=.08f;}
    assert(sprout_loop_load(d,old,old,Bar,48000,1));
    sprout_loop_controls(d,1,100,100,100,0);sprout_reset(d);
    render(d,5*Step,193);
    SproutLoopCursor c;
    assert(l[2*Step+1200]==.25f && sprout_loop_cursor(d,2*Step+1200,&c));
    assert(c.active && c.start==0 && fabsf(c.position*Bar-1200)<.1f);
    assert(!power(l+4*Step,Step) && sprout_loop_cursor(d,-1,&c) && !c.active);
    assert(fabsf(c.phase*Bar-5*Step)<1.1f);
    sprout_free(d);
    puts("PASS: phrase cursor clears after a short donor, rests, disable and reset");
}
int main(void){
    calibration();transport();recording_join();mixed_join();levels();edits();sustain();original_speed();continuous();meter();routing();
    for(int mode=0;mode<3;mode++)connected_edits(mode);
    cursor_edits(100,0);cursor_edits(0,100);cursor_tail();
    return 0;
}
