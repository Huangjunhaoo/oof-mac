// C + 0. Only public playback and cursor APIs, no device. A stereo
// quadrature probe reveals the actual direction of the moving head.
// A different probe tags the live and past signals on opposite sides.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

enum { Step=6000, Beat=4*Step, Bar=4*Beat, Tag=Beat+Step,
       Release=Beat+Beat*55/100, Capacity=24*18000, Half=8, Scratch=9 };
typedef struct {float l[Capacity],r[Capacity];} Take;
static Take out,ref,base;
enum { Circle, History, Left, Right, SparseKick, Early, Swung, Late, Soft, Dense, Stream, Pickup, Surprise, Ringing, Crisp, Single, Flick, Phrase };
static DSP *probeTouch(int shape,int tempo,int steps,int unit,int accent,float strength,float gain){
    DSP*d=sprout_new();assert(d);
    float l[18000],r[18000];
    int step=720000/tempo;
    assert(step<=18000 && step>0);
    for(int j=0;j<steps;j++){
        for(int k=0;k<step;k++){
            int t=j*step+k;
            // A slight phase bend keeps an accidental fixed-period
            // offset from looking like a match to the dry reference.
            double phase=6.283185307179586*(t/96.+.27*sin(t*.00097));
            l[k]=.22*cos(phase);r[k]=.22*sin(phase);
            if(shape==SparseKick && (j || k>=step/2))l[k]=r[k]=0;
            if(shape==Phrase){
                // Keep the first push identical. A second, isolated hit is
                // heard live by the detector but is not under the read head.
                float amp=j==accent?strength:j==0 || j==8 || j==12?1.f:0.f;
                amp*=gain*fminf(1.f,k/96.f)*fmaxf(0,fminf(1.f,(step*.91f-k)/200.f));
                l[k]*=amp;r[k]*=amp;
            }else if(shape>=Early){
                int delay=shape==Swung?817:0;
                int hit=shape==Late || shape==Pickup?3:2;
                int off=t-hit*step-delay;
                if(t<hit*step)off=t;
                if(shape==Stream || ((shape==Dense || shape==Pickup) && t>=step*4))off=t%step;
                if(shape==Surprise && t>=3*step+step/4)off=t-3*step-step/4;
                float g=off<0?0:fminf(1,off/144.f)*expf(-off/(.87f*step));
                if(shape==Soft && t>=hit*step)g*=.28f;
                if(shape==Ringing){
                    int dt=t-(3*step+827);
                    g=dt<0?0:fminf(1,dt/80.f)*expf(-dt/(4.4f*step));
                }
                if(shape>=Crisp){
                    int dt=t-(shape==Crisp?4:shape==Single?8:12)*step;
                    g=dt<0 || dt>1440?0:fminf(1,dt/64.f)*expf(-dt/585.f);
                }
                l[k]*=g;r[k]*=g;
            }
            if(shape==Left)r[k]=0;
            if(shape==Right)l[k]=0;
            if(accent>=0 && shape!=Phrase){
                int length=tempo==60?2:1;
                int at=j-accent;
                // In the slow six, isolated downbeats would spend the
                // bar's one reply before the third beat. Cue it on '&'.
                int offset=length-1;
                float amp=at>=0 && at<length?strength:j==offset || j==accent-4+offset?1.f:0.f;
                float rise=at==1?1.f:fminf(1.f,k/96.f);
                float fall=at==0 && length==2?1.f:fminf(1.f,(step-k)/96.f);
                amp*=gain*rise*fall;
                l[k]*=amp;r[k]*=amp;
            }
            if(shape==History){
                if(t<Tag)r[k]=0;
                else l[k]=0;
            }
        }
        assert(sprout_add(d,l,r,step,48000,0));
    }
    sprout_set(d,0,tempo*10);sprout_set(d,1,100);sprout_set(d,2,0);
    sprout_set(d,3,0);sprout_set(d,4,0);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,8,308);sprout_set(d,12,steps);
    sprout_set(d,31,steps);sprout_source_unit(d,unit);sprout_set(d,42,Scratch);
    const int book[]={0,(4<<8)|1,(1<<24)|(7<<8)|21,(6<<8)|9,(6<<8)|21};
    sprout_meter_book(d,book,5);sprout_prepare(d);
    return d;
}
static DSP *probeMeter(int shape,int tempo,int steps,int unit){
    return probeTouch(shape,tempo,steps,unit,-1,1.f,1.f);
}
static DSP *probe(int shape,int tempo){return probeMeter(shape,tempo,16,4);}
static void run(DSP*d,Take*t,int start,int end,int block){
    assert(start>=0 && start<=end && end<=Capacity && block>0);
    for(int i=start;i<end;i+=block)
        sprout_run(d,end-i<block?end-i:block,t->l+i,t->r+i);
    for(int i=start;i<end;i++)
        assert(isfinite(t->l[i]) && isfinite(t->r[i]) &&
               fabsf(t->l[i])<.991f && fabsf(t->r[i])<.991f);
}
static void held(DSP*d,Take*t,int n,int block,int on){
    sprout_set(d,7,on?2:0);sprout_reset(d);
    run(d,t,0,n,block);
}
static int same(const Take*x,const Take*y,int start,int end){
    assert(start>=0 && start<end && end<=Capacity);
    int n=(end-start)*sizeof(float);
    return !memcmp(x->l+start,y->l+start,n) && !memcmp(x->r+start,y->r+start,n);
}
static double energy(const float*x,int start,int end){
    double sum=0;
    for(int i=start;i<end;i++)sum+=x[i]*x[i];
    return sqrt(sum/(end-start));
}
// Count a change in direction only once the movement is sustained. A
// flat spot at the turnaround or an interpolated zero is not a new stroke.
static int gestures(int start,int end,int canDouble){
    int back=0,ahead=0,longest=0,returns=0,pulls=0,dir=0;
    for(int i=start+1;i<end;i++){
        float determinant=out.l[i-1]*out.r[i]-out.r[i-1]*out.l[i];
        if(determinant<-.00035f){
            back++;ahead=0;
            if(back>longest)longest=back;
            if(back==128 && dir!=-1){dir=-1;pulls++;}
        }else if(determinant>.00035f){
            ahead++;back=0;
            if(ahead==128 && dir==-1){dir=1;returns++;}
        }else back=ahead=0;
    }
    if(pulls<1 || pulls>1+canDouble || returns!=pulls || longest<=480)
        fprintf(stderr,"frames [%d,%d): pulls %d returns %d longest %d\n",start,end,pulls,returns,longest);
    assert(pulls>=1 && pulls<=1+canDouble && returns==pulls && longest>480);
    return pulls;
}
static float velocity(int i);
static int listenFrames(int step){return (int)fmin(1344,lround(.4*step));}
// Check the rendered stereo orbit. Each direction must last a complete
// subdivision. There may be a crossfade only on the final exit. Even
// at zero velocity the two channels must not be gated into silence.
static void motion(int first,double step,int cells,int shortHit){
    for(int k=0;k<cells;k++){
        int a=first+(int)lround(k*step)+(k?4:160);
        int b=first+(int)lround((k+1)*step)-(k==cells-1?265:4);
        int correct=0,quiet=0,wrong=0;
        for(int i=a;i<b;i++){
            float v=(k&1)?-velocity(i):velocity(i);
            if(v>.003f)correct++;
            if(v<-.02f)wrong++;
            if(hypotf(out.l[i],out.r[i])<.001f)quiet++;
        }
        if(correct<(b-a)*.90 || wrong>(shortHit?40:4) || quiet>4)
            fprintf(stderr,"at %d cell %d length %d direction %d wrong %d quiet %d\n",first,k,b-a,correct,wrong,quiet);
        assert(correct>(b-a)*.90 && wrong<=(shortHit?40:4) && quiet<=4);
    }
}
static void opening(int at,int step){
    int mid=at+8*step,hit=mid+4*step;
    assert(same(&base,&out,at,at+5*step));
    assert(gestures(at+5*step,mid,0)==1);
    assert(same(&base,&out,mid,hit+listenFrames(step)));
    motion(hit,step,4,0);
}
static void groove(int tempo){
    DSP*d=probe(Circle,tempo);
    int step=720000/tempo,bar=16*step,n=tempo==120?2*bar:bar;
    held(d,&base,n,139,0);held(d,&out,n,173,1);
    if(tempo==40){
        assert(same(&out,&base,0,4*step+listenFrames(step)));
        motion(4*step,2*step,2,0);
        assert(same(&out,&base,8*step,bar));
    }else for(int i=0;i<n;i+=bar)opening(i,step);
    held(d,&ref,n,509,1);assert(same(&out,&ref,0,n));
    sprout_set(d,FXMorphAmount,0);
    held(d,&out,n,337,1);assert(same(&out,&base,0,n));
    sprout_set(d,FXMorphAmount,100);sprout_set(d,13,1);
    held(d,&ref,n,311,0);held(d,&out,n,191,1);assert(same(&out,&ref,0,n));
    sprout_free(d);
    printf("PASS: 4/4 at %d BPM, tempo-dependent strokes, protected attacks, exact dry at amount 0 and compare\n",tempo);
}
// A single designated long group, one short answer and otherwise
// untouched audio. The expected starts are in eighths, set independently
// for each meter below.
static void oddBar(int first,int eighths,int longAt,int reply,int lap){
    int full=first+2*Step*longAt,answer=first+2*Step*reply;
    int n=lap%4==1?3:4;
    int a=answer+(lap%4==3?2:1)*Step;
    int b=full+(lap%4==3?3*Step:listenFrames(Step));
    int end=full+(lap%4==3?5:n)*Step;
    if(lap%4==3)assert(gestures(b,end,0)==1);
    else motion(full,Step,n,0);
    assert(gestures(a,a+2*Step,0)==1);
    for(int i=first;i<first+eighths*2*Step;i++){
        if((i>=a && i<a+2*Step)||(i>=b && i<end))continue;
        assert(out.l[i]==base.l[i] && out.r[i]==base.r[i]);
    }
}
static void alternating(void){
    DSP*d=probe(Circle,120);
    sprout_meter_sequence(d,1|(2<<6),0);
    assert(sprout_meter_count(d)==2);
    int wrap=Bar+14*Step,n=wrap+Bar;
    held(d,&base,n,311,0);held(d,&out,n,211,1);
    for(int start=0;start<=wrap;start+=wrap){
        opening(start,Step);
    }
    oddBar(Bar,7,4,0,0);
    held(d,&ref,n,493,1);assert(same(&out,&ref,0,n));
    sprout_free(d);
    puts("PASS: 4/4 to 7/8 to 4/4, independent groups and no leakage across bar lines");
}
static void groups(int eighths,int mask){
    DSP*d=probe(Circle,120);
    sprout_meter(d,(1<<24)|(eighths<<8)|mask,0);
    int bar=eighths*2*Step;
    held(d,&base,2*bar,293,0);held(d,&out,2*bar,177,1);
    for(int start=0;start<2*bar;start+=bar){
        if(eighths==6){
            for(int at=start;at<start+bar;at+=6*Step){
                assert(same(&base,&out,at,at+3*Step));
                assert(gestures(at+3*Step,at+6*Step,0)==1);
            }
        }else if(eighths==5)oddBar(start,5,mask==9?0:2,mask==9?3:0,0);
        else if(eighths==7)oddBar(start,7,mask==41?0:mask==37?2:4,mask==41?5:0,0);
    }
    sprout_free(d);
    printf("PASS: %d/8 mask %d, group-aligned motions, accents protected across two bars\n",eighths,mask);
}
static void release(void){
    DSP*d=probe(Circle,120);
    held(d,&base,Bar,151,0);
    held(d,&out,Beat,137,0);
    sprout_set(d,7,2);run(d,&out,Beat,Release,137);
    assert(!same(&base,&out,Release-480,Release));
    sprout_set(d,7,0);run(d,&out,Release,Bar,137);
    float jump=0;
    int recovery=0;
    for(int i=Release;i<Bar;i++){
        if(out.l[i]!=base.l[i] || out.r[i]!=base.r[i])recovery=i+1-Release;
        if(i<Release+480)
            jump=fmaxf(jump,hypotf(out.l[i]-out.l[i-1],out.r[i]-out.r[i-1]));
    }
    assert(recovery>0 && recovery<=264 && jump<.16f);
    assert(same(&base,&out,Release+264,Bar));
    sprout_free(d);
    printf("PASS: release at 55%% of beat 2, max delta %.4f, sample-identical again in %.2f ms\n",jump,recovery/48.);
}
static void replacement(void){
    DSP*d=probe(History,120);
    held(d,&base,Bar,131,0);held(d,&out,Bar,383,1);
    assert(energy(base.l,Tag+600,Tag+Step)<1e-6);
    // Real dry replacement: hear L from before the turnaround while
    // the corresponding live R, which is still playing, is absent.
    int frames=0;
    for(int i=Tag+480;i+240<2*Beat;i+=240){
        if(energy(out.l,i,i+240)>.055 && energy(base.r,i,i+240)>.09 &&
           energy(out.r,i,i+240)<.004)frames+=240;
    }
    assert(frames>=480 && same(&out,&base,2*Beat,3*Beat));
    printf("PASS: fresh R replaced by prior L for %.1f ms during first pull\n",frames/48.);
    sprout_free(d);
}
static void route(void){
    DSP*d=probe(Left,120),*b=probe(Right,120);
    sprout_meter(b,(1<<24)|(7<<8)|21,0);
    sprout_pair(d,b);sprout_meter_link(d,0);
    for(int lane=1;lane<=3;lane++){
        sprout_set(d,RouteMorph,lane);
        held(d,&base,Bar,313,0);held(d,&out,Bar,137,1);
        assert(!!memcmp(base.l,out.l,sizeof(float)*Bar)==!!(lane&1));
        assert(!!memcmp(base.r,out.r,sizeof(float)*Bar)==!!(lane&2));
        SproutCursor ca,cb;
        assert(sprout_cursor(d,Bar-1,&ca) && sprout_cursor(b,Bar-1,&cb));
        assert(ca.frame==cb.frame && ca.pulse==15 && cb.pulse==1);
    }
    // Mute during the scratch, after accumulating loud history.
    held(d,&out,Tag+480,151,1);
    sprout_track_gain(d,0);sprout_track_gain(b,0);
    run(d,&out,Tag+480,Bar,257);
    assert(!energy(out.l,Tag+960,Bar) && !energy(out.r,Tag+960,Bar));
    sprout_pair(d,NULL);sprout_free(b);sprout_free(d);
    puts("PASS: C0 A/B/both, no crossfeed, 7/8 and 4/4 keep their clocks, both faders mute");
}
static void commonPhrase(void){
    DSP*d=probe(Circle,120);
    held(d,&base,Bar,197,0);
    sprout_track_gain(d,0);
    // A phrase is the only audible source. Single-lane patches must
    // leave it alone. On both lanes the same 2/4 pattern must hold.
    assert(sprout_loop_load(d,base.l,base.r,Bar,48000,1));
    sprout_loop_controls(d,1,100,100,0,0);
    for(int lane=1;lane<=3;lane++){
        sprout_set(d,RouteMorph,lane);
        held(d,&ref,Bar,313,0);held(d,&out,Bar,317,1);
        assert(same(&base,&ref,0,Bar));
        if(lane==RouteBoth){
            opening(0,Step);
        }else assert(same(&base,&out,0,Bar));
    }
    sprout_free(d);
    puts("PASS: C0 scratches a shared Quick Cook phrase on A+B only, even with the lane fader at zero");
}
static void switching(DSP*d,Take*t,int block,int step){
    // Start with no history. Enter/leave C0 while C is held, retrigger
    // just before a grid edge, then run beyond the history wrap.
    sprout_set(d,42,Scratch);
    held(d,t,step*2+91,block,1);
    sprout_set(d,42,7);run(d,t,step*2+91,step*5-17,block);
    sprout_set(d,42,Scratch);run(d,t,step*5-17,step*6+91,block);
    sprout_set(d,7,0);run(d,t,step*6+91,step*6+123,block);
    sprout_set(d,7,2);run(d,t,step*6+123,step*15,block);
    sprout_set(d,7,0);run(d,t,step*15,step*16,block);
}
static void extremes(void){
    DSP*d=probe(Circle,120);
    int bpm[]={400,1200,1630,2400};
    for(int k=0;k<4;k++){
        int step=7200000/bpm[k],n=16*step;
        sprout_set(d,0,bpm[k]);sprout_set(d,39,k==0?-120:k==3?120:0);
        sprout_set(d,40,k&1);
        switching(d,&out,59,step);switching(d,&ref,511,step);
        assert(same(&out,&ref,0,n));
        held(d,&base,n,143,0);
        assert(same(&out,&base,15*step+264,n));
        assert(!same(&out,&base,(k==0?6:13)*step,15*step));
    }
    sprout_free(d);
    puts("PASS: C0 startup, held switching, rapid re-entry, history wrap, pitch, 40/120/163/240 BPM, Q and block invariance");
}
// A gap in the second beat should elicit the first beat's attack once.
// A completely silent pair must not pull the same attack a second time.
static void sparseKick(void){
    DSP*d=probe(SparseKick,120);
    held(d,&base,Bar,149,0);held(d,&out,Bar,337,1);
    assert(same(&base,&out,0,Tag));
    assert(energy(base.l,Tag,2*Beat)<1.e-5);
    assert(energy(out.l,Tag,2*Beat)>.025);
    assert(energy(out.r,Tag,2*Beat)>.025);
    assert(same(&base,&out,2*Beat,Bar));
    sprout_free(d);
    puts("PASS: sparse backbeat borrows group head, next silent group stays silent");
}
// Use only the rendered stereo phase here. Track a sustained rewind,
// then identify each forward crossing, even the second stroke of a
// double. Neither the scheduling flags nor the RNG are test inputs.
static float velocity(int i);
static unsigned pushMap(int n,double step,int *worst){
    unsigned map=0;
    int back=0;
    for(int i=1;i<n;i++){
        float v=velocity(i);
        if(v<-.32f && hypotf(out.l[i],out.r[i])>.04f){back++;continue;}
        if(back<.2*step){back=0;continue;}
        // Phase is undefined at the zero-gain reversal. Reject an
        // isolated phase wrap there before measuring forward speed.
        if(v<.85f || v>2.f || hypotf(out.l[i],out.r[i])<.001f)continue;
        // A reverse pass over a loop splice can change phase for a
        // sample or two. Require sustained forward travel after it.
        int ahead=0;
        for(int j=i;j<i+48 && j<n;j++)if(velocity(j)>.5f)ahead++;
        if(ahead<40)continue;
        int cell=(int)lround(i/step),error=abs(i-(int)lround(cell*step));
        if(error>*worst)*worst=error;
        assert(error<96 && cell>=1 && cell<16 && !(map&(1u<<cell)));
        map|=1u<<cell;
        back=0;
    }
    return map;
}
// Single strokes are measured by the forward crossing. In the connected
// figure verify all signed velocities instead (a turn is not a new hit).
static unsigned phraseMap(int frames,double step,int lap,int*worst){
    int cells=lap%4==0?4:lap%8==5?3:0;
    if(!cells)return pushMap(frames,step,worst);
    int hit=(int)lround(12*step);
    motion(hit,step,cells,0);
    return pushMap(hit,step,worst)|(((1u<<(cells-1))-1)<<13);
}
static void checkMap(unsigned map,int bar,int fast){
    unsigned a=1u<<6,b=1u<<14;
    // Always leave one backbeat as a reference. Never place a return
    // on the kick or the snare. A full answer lands on 4-e-&-a.
    switch(bar%4){
    case 0:assert(map==(a|(7u<<13)));break;
    case 1:
        if(bar&4)assert(map==(a|(3u<<13)));
        else assert(map==(a|(1u<<15)) || map==(a|(1u<<10)|b));
        break;
    case 2:assert(map==((1u<<2)|b) || map==((1u<<3)|b));break;
    default:assert(map==(a|(1u<<15)|((fast || (bar&4))?0:b)));
    }
}
static void gesturesAndLock(void){
    DSP*d=probe(Circle,120);
    held(d,&base,Bar,87,0);sprout_set(d,6,0);
    sprout_set(d,7,2);sprout_reset(d);
    int types=0,worst=0;
    unsigned seen[12];
    float jump=0;
    for(int lap=0;lap<12;lap++){
        run(d,&out,0,Bar,139);
        unsigned map=phraseMap(Bar,Step,lap,&worst);
        checkMap(map,lap,0);
        int known=0;
        for(int j=0;j<types;j++)if(seen[j]==map)known=1;
        if(!known)seen[types++]=map;
        for(int beat=0;beat<Bar;beat+=Beat){
            int clean=beat==3*Beat && (map&(1u<<13)) ? listenFrames(Step):Step;
            assert(same(&out,&base,beat,beat+clean));
        }
        for(int g=0;g<2;g++){
            int start=g*2*Beat;
            if(g && (map&(1u<<13)))continue;
            int count=gestures(start+Step,start+2*Beat,1);
            assert(count==__builtin_popcount((map>>(g*8))&255));
        }
        for(int i=1;i<Bar;i++)
            jump=fmaxf(jump,hypotf(out.l[i]-out.l[i-1],out.r[i]-out.r[i-1]));
        if(lap==0 || lap==1 || lap==2 || lap==5 || lap==7){
            sprout_set(d,6,1);
            run(d,&ref,0,Bar,259);assert(same(&out,&ref,0,Bar));
            sprout_set(d,6,0);
        }
    }
    assert(types==7 && jump<.065f);
    sprout_set(d,6,1);
    run(d,&ref,0,Bar,509);assert(same(&out,&ref,0,Bar));
    run(d,&ref,0,Bar,191);assert(same(&out,&ref,0,Bar));
    sprout_set(d,6,0);
    run(d,&ref,0,Bar,311);assert(!same(&out,&ref,Tag,Bar));
    held(d,&out,Capacity,67,1);held(d,&ref,Capacity,501,1);
    assert(same(&out,&ref,0,Capacity));
    sprout_set(d,6,1);held(d,&out,Capacity,139,1);
    for(int k=1;k<=2;k++){
        assert(!memcmp(out.l+Tag,out.l+Tag+k*Bar,(Bar-Tag)*sizeof(float)));
        assert(!memcmp(out.r+Tag,out.r+Tag+k*Bar,(Bar-Tag)*sizeof(float)));
    }
    sprout_free(d);
    printf("PASS: 12 bars, %d return patterns, Q lock and release, worst grid error %.2f ms, max delta %.4f\n",types,worst/48.,jump);
}
static float velocity(int i){
    float c=out.l[i-1]*out.r[i]-out.r[i-1]*out.l[i];
    float d=out.l[i-1]*out.l[i]+out.r[i-1]*out.r[i];
    return atan2f(c,d)*96.f/6.28318530718f;
}
// Use the phase of the rendered stereo pair to measure actual direction.
static void gridTiming(int tempo){
    DSP*d=probe(Circle,tempo);
    double u=720000./tempo;
    int n=(int)ceil(16*u),worst=0,shortest=n;
    held(d,&base,n,113,0);held(d,&out,n,343,1);
    float fastest=0;
    if(tempo==40){
        motion((int)ceil(4*u),2*u,2,0);
        held(d,&ref,n,79,1);
        assert(same(&out,&ref,0,n));
        sprout_free(d);
        puts("PASS: 40 BPM, one continuous eighth pair, block invariant");
        return;
    }
    motion((int)ceil(12*u),u,4,0);
    {
        int start=(int)ceil(5*u),turn=(int)ceil(6*u);
        int back=0,forward=0;
        float peak=0;
        for(int i=start+1;i<=turn+64;i++){
            if(hypotf(out.l[i],out.r[i])<.09f)continue;
            if(velocity(i)<-.40f)back++;
            if(i>turn-360 && !forward && velocity(i)>.85f)forward=i;
        }
        if(back<shortest)shortest=back;
        if(abs(forward-turn)>worst)worst=abs(forward-turn);
        assert(forward && abs(forward-turn)<96 && back>(turn-start)*.52);
        for(int i=turn+24;i<turn+.48*u;i++)peak=fmaxf(peak,velocity(i));
        assert(peak>1.45f && peak<1.95f);
        fastest=fmaxf(fastest,peak);
        assert(velocity(turn+(int)(u*.78))<.52f);
        assert(same(&base,&out,0,start-1));
    }
    held(d,&ref,n,79,1);assert(same(&out,&ref,0,n));
    sprout_free(d);
    printf("PASS: %d BPM, push <= %.2f ms off grid, audible pull >= %.1f ms, peak %.2fx\n",tempo,worst/48.,shortest/48.,fastest);
}
// Match the stereo phase mark to show we return to the actual delayed
// cue, yet move forward again at exactly the same transport offbeat.
static void drumTiming(void){
    for(int shape=Early;shape<=Late;shape++){
        DSP*d=probe(shape,120);
        held(d,&base,Bar,113,0);held(d,&out,Bar,343,1);
        int at=6*Step,hit=shape==Late?3*Step:2*Step+(shape==Swung?817:0);
        assert(same(&base,&out,0,Tag));
        assert(energy(out.l,at,at+600)>.08 && energy(out.r,at,at+600)>.08);
        int best=-1;
        double error=1e8;
        for(int lead=0;lead<=240;lead++){
            double sum=0;
            for(int k=0;k<48;k++){
                int i=hit+lead+k;
                sum+=hypotf(out.l[at+k]/(.75f*1.12201845f)-base.l[i],out.r[at+k]/(.75f*1.12201845f)-base.r[i]);
            }
            if(sum<error){error=sum;best=lead;}
        }
        printf("Cue offset %d, marker +%d frames, mean error %.5f\n",hit-2*Step,best,error/48.);
        assert(best<96 && error/48.<.025);
        held(d,&ref,Bar,79,1);assert(same(&out,&ref,0,Bar));
        assert(energy(out.l,9*Step,Bar)<.002);
        sprout_free(d);
    }
    puts("PASS: three different attacks return on the same offbeat");
}
static void drumPhrases(void){
    DSP*d=probe(Early,120),*g=probe(Soft,120);
    sprout_set(d,6,0);sprout_set(g,6,0);
    held(d,&base,Bar,149,0);
    sprout_set(d,7,2);sprout_reset(d);
    sprout_set(g,7,2);sprout_reset(g);
    static Take ghost;
    held(g,&ghost,Bar,169,0);sprout_set(g,7,2);sprout_reset(g);

    for(int lap=0;lap<12;lap++){
        run(d,&out,0,Bar,181);run(g,&ref,0,Bar,107);
        if(lap%4!=2){
            assert(same(&base,&out,0,Tag) && same(&ghost,&ref,0,Tag));
            assert(energy(out.l,6*Step,6*Step+1200)>.07);
            assert(same(&base,&out,7*Step,2*Beat));
        }else{
            assert(same(&base,&out,0,Step) && same(&ghost,&ref,0,Step));
            assert(!same(&base,&out,Step,Beat) && same(&base,&out,Beat,2*Beat));
        }
    }
    sprout_set(d,6,1);run(d,&ref,0,Bar,421);assert(same(&out,&ref,0,Bar));
    sprout_free(g);sprout_free(d);
    puts("PASS: no missing bars, protected backbeat, no premature pull on ghost notes, Q freeze");
}
// Exercise all phrase positions against a non-integer frame clock.
// Q off means changing meter/phrase state cannot rely on loop resets.
static void fractionPhrases(int tempo){
    DSP*d=probe(Circle,tempo);
    double step=720000./tempo;
    int worst=0;
    sprout_set(d,6,0);sprout_set(d,7,2);sprout_reset(d);
    for(int j=0;j<8;j++){
        int n=(int)ceil(16*(j+1)*step)-(int)ceil(16*j*step);
        run(d,&out,0,n,j&1?83:503);
        checkMap(phraseMap(n,step,j,&worst),j,tempo>180);
    }
    sprout_free(d);
    printf("PASS: all eight bars at %d BPM, maximum forward error %.2f ms\n",tempo,worst/48.);
}
static void oddPhrases(int alternate){
    DSP*d=probe(Circle,120),*dry=probe(Circle,120);
    for(int j=0;j<2;j++){
        DSP*src=j?d:dry;
        if(alternate)sprout_meter_sequence(src,1|(2<<6),0);
        else sprout_meter(src,(1<<24)|(7<<8)|41,0);
        sprout_set(src,6,0);sprout_set(src,7,j?2:0);sprout_reset(src);
    }
    int worst=0;
    for(int j=0;j<8;j++){
        int common=alternate && !(j&1);
        int n=common?Bar:14*Step;
        run(dry,&base,0,n,259);run(d,&out,0,n,137);
        if(common){checkMap(phraseMap(n,Step,j,&worst),j,0);continue;}
        int reply=alternate?0:(j%4==2?3:5);
        oddBar(0,7,alternate?4:0,reply,j);
    }
    sprout_free(d);sprout_free(dry);
    puts(alternate?"PASS: alternating 4/4 and 7/8 (2+2+3)":"PASS: 7/8 (3+2+2), all variations inside groups");
}
// Dense hats should not cancel, reschedule or muffle a grid stroke.
static void continuousHits(void){
    DSP*d=probe(Stream,120);
    held(d,&base,Bar,175,0);
    sprout_set(d,6,0);sprout_set(d,7,2);sprout_reset(d);
    int worst=0;
    for(int j=0;j<8;j++){
        run(d,&out,0,Bar,221);
        unsigned map=phraseMap(Bar,Step,j,&worst);
        checkMap(map,j,0);
        for(int pos=0;pos<Bar;pos+=Beat){
            int clean=pos==3*Beat && (map&(1u<<13)) ? listenFrames(Step):Step;
            assert(same(&out,&base,pos,pos+clean));
        }
        for(int cell=1;cell<16;cell++)if(map&(1u<<cell)){
            if(cell>=13 && (map&(1u<<13)))continue;
            int t=cell*Step,reverse=0;
            for(int i=t-Step+1;i<t;i++)
                if(velocity(i)<-.4f && hypotf(out.l[i],out.r[i])>.045f)reverse++;
            int second=!!(map&(1u<<(cell-1)));
            int turn=cell==13 ? 3*Step/5:Step;
            assert(reverse>(second?turn/4:turn/2));
            float gain=cell==13?.55f:cell==14 && second?.69f:cell==15 && second?.52f:.75f;
            assert(energy(out.l,t,t+Step/4)>.07*gain);
        }
    }
    sprout_set(d,6,1);run(d,&ref,0,Bar,73);assert(same(&ref,&out,0,Bar));
    sprout_free(d);
    puts("PASS: audible rewind over dense hats, no off-grid retrigger, Q stability");
}
static void accentSafety(void){
    for(int kind=Dense;kind<=Surprise;kind++){
        if(kind==Stream)continue;
        DSP*d=probe(kind,120);
        held(d,&base,Bar,211,0);
        held(d,&out,Bar,117,1);held(d,&ref,Bar,341,1);
        assert(same(&out,&ref,0,Bar));
        int hit=kind==Surprise?3*Step+Step/4:4*Step;
        assert(same(&base,&out,0,Tag));
        assert(!same(&base,&out,Tag,7*Step));
        assert(same(&base,&out,7*Step,8*Step));
        float jump=0;
        for(int i=1;i<8*Step;i++)if(i%Step>180 && i%Step<Step-16)
            jump=fmaxf(jump,hypotf(out.l[i]-out.l[i-1],out.r[i]-out.r[i-1]));
        assert(jump<.1f);sprout_free(d);
        printf("PASS: protected accent %d, no retrigger, max delta %.4f\n",hit,jump);
    }
}
static void lateKey(void){
    DSP*d=probe(Circle,120);
    held(d,&base,Bar,131,0);
    held(d,&out,Tag+Step/2,299,0);
    sprout_set(d,7,2);run(d,&out,Tag+Step/2,Bar,313);
    assert(same(&base,&out,0,6*Step));
    gestures(6*Step,8*Step,0);
    motion(3*Beat,Step,4,0);
    sprout_free(d);
    d=probe(Early,120);
    held(d,&base,Bar,131,0);

    for(int i=0;i<2;i++){
        int press=i?2*Step+Step*3/4:2*Step+600;
        held(d,&out,press,299,0);
        sprout_set(d,7,2);run(d,&out,press,Bar,215);
        assert(same(&base,&out,0,3*Step));
        assert(!same(&base,&out,3*Step,5*Step));
        if(!i)ref=out;else assert(same(&ref,&out,0,Bar));
    }
    sprout_free(d);
    puts("PASS: two presses in one grid cell get the same full stroke, no mid-pull entry");
}
// B plays a different meter and dense sixteenths. Its accents must
// not change the time at which the needle first moves on A+B.
static void oneClock(void){
    DSP*d=probe(Circle,120),*b=probe(Stream,120);
    sprout_meter(b,(1<<24)|(7<<8)|21,0);
    sprout_pair(d,b);sprout_meter_link(d,0);sprout_set(d,RouteMorph,RouteBoth);
    held(d,&base,Bar,139,0);held(d,&out,Bar,337,1);
    assert(same(&base,&out,0,Tag) && !same(&base,&out,Tag,2*Beat));
    sprout_track_gain(d,0);
    held(d,&base,Bar,139,0);held(d,&out,Bar,337,1);
    assert(!same(&base,&out,0,Tag));
    sprout_set(d,RouteMorph,RouteB);held(d,&ref,Bar,251,1);
    assert(same(&out,&ref,0,Bar));
    // Zero density silences A without touching its fader. Both moving
    // heads must follow B's 7/8 groups, including the wrap at step 14.
    sprout_track_gain(d,100);sprout_set(d,1,0);
    for(int mode=Half;mode<=Scratch;mode++){
        sprout_set(d,42,mode);
        sprout_set(d,RouteMorph,RouteBoth);held(d,&out,Bar,337,1);
        sprout_set(d,RouteMorph,RouteB);held(d,&ref,Bar,251,1);
        assert(!same(&out,&base,0,Bar) && same(&out,&ref,0,Bar));
    }
    sprout_pair(d,NULL);sprout_free(b);sprout_free(d);
    puts("PASS: A+B follows A, then B's meter with A muted or at zero density, C9 and C0");
}
// A sustained tail crossing into the next cell must not steal the cue.
// Identify a known stereo attack by its phase, independently of timing flags.
static void ringingCue(void){
    DSP*d=probe(Ringing,120);
    held(d,&base,Bar,71,0);held(d,&out,Bar,391,1);
    int at=6*Step,hit=3*Step+827;
    assert(same(&base,&out,0,Tag));
    float best=100;
    for(int lag=0;lag<32;lag++){
        float distance=0;
        for(int j=0;j<72;j++)distance+=hypotf(out.l[at+j]/(.75f*1.12201845f)-base.l[hit+j+lag],out.r[at+j]/(.75f*1.12201845f)-base.r[hit+j+lag]);
        best=fminf(best,distance/72.f);
    }
    printf("Ringing drum cue, mean stereo error %.6f\n",best);
    assert(best<.025f);
    held(d,&ref,Bar,119,1);assert(same(&out,&ref,0,Bar));
    sprout_free(d);
}
// A short, percussive hit should bend for an audible length of time
// instead of reading an empty cell followed by a near-normal retrigger.
static void shortPull(void){
    DSP*d=probe(Crisp,120);
    held(d,&base,Bar,301,0);held(d,&out,Bar,91,1);
    int turn=6*Step,back=0;
    float speed=0;
    for(int j=turn-Step;j<turn;j++)
        if(hypotf(out.l[j],out.r[j])>.028f && velocity(j)<-.18f)back++;
    for(int j=turn+48;j<turn+520;j++)if(hypotf(out.l[j],out.r[j])>.028f)speed=fmaxf(speed,velocity(j));
    printf("Short drum, audible reverse %.2f ms, first push %.2fx\n",back/48.f,speed);
    assert(back>1350 && speed>1.50f && speed<2.25f);
    assert(same(&base,&out,0,Tag) && same(&base,&out,7*Step,Bar));
    held(d,&ref,Bar,476,1);assert(same(&out,&ref,0,Bar));
    sprout_free(d);
}
// In the two-stroke figure a second reply cannot reuse the same
// isolated kick. On a final double both passes sit on the same strike.
static void sparsePairs(void){
    DSP*d=probe(Single,120);
    sprout_set(d,6,0);sprout_set(d,8,3);
    held(d,&base,Bar,173,0);held(d,&out,2*Bar,319,1);
    int start=Bar+10*Step;
    assert(energy(out.l,start,start+720)>.03);
    assert(same(&base,&out,0,8*Step));
    assert(!energy(out.l,Bar+12*Step,2*Bar));
    sprout_free(d);
    d=probe(Flick,120);
    sprout_set(d,6,0);sprout_set(d,8,3);
    held(d,&out,3*Bar,319,1);run(d,&out,0,Bar,113);
    int active=0;
    for(int i=14*Step;i<15*Step;i++){
        if(hypotf(out.l[i],out.r[i])>.035f)active++;
    }
    printf("Audible short double %.2f ms\n",active/48.f);
    assert(energy(out.l,14*Step,14*Step+600)>.03);
    assert(energy(out.l,15*Step,15*Step+600)>.03);
    assert(active>Step*.5f);
    sprout_free(d);
    puts("PASS: sparse pairs need a fresh stroke, short double stays on the drum");
}
static double level(const Take*t,int first,int end){
    return hypot(energy(t->l,first,end),energy(t->r,first,end));
}
static void recordedGroups(void){
    // Native loop, no meter code. Check the same focus group as the UI.
    const int beats[]={5,7,9,11,13,15,5,7,9};
    const int unit[]={2,2,2,2,2,2,4,4,4};
    const int focus[]={0,4,6,4,10,8,0,4,6};
    for(int i=0;i<9;i++){
        int steps=beats[i]*unit[i],n=steps*Step;
        int start=(focus[i]*unit[i]+(unit[i]==4?8:0))*Step;
        DSP*d=probeMeter(Circle,120,steps,unit[i]);
        held(d,&base,n,173,0);held(d,&out,n,421,1);
        assert(same(&base,&out,start,start+listenFrames(Step)));
        motion(start,Step,4,0);
        int end=start+4*Step;
        if(unit[i]==2)assert(same(&base,&out,end,end+2*Step));
        held(d,&ref,n,139,1);assert(same(&out,&ref,0,n));
        sprout_free(d);
    }
    puts("PASS: native 5/7/9/11/13/15 eighths and 5/7/9 quarters match the displayed groups");
}
static void sixteenths(void){
    int hit=12*Step;
    DSP*d=probe(Flick,120);
    held(d,&base,2*Bar,257,0);
    held(d,&out,2*Bar,159,1);
    // Nothing exists in the recording except a single short stroke on
    // beat four. Measure each attack independently of the phase probe.
    assert(same(&base,&out,0,hit+listenFrames(Step)));
    assert(same(&base,&out,Bar,Bar+hit));
    motion(hit,Step,4,1);
    assert(!memcmp(out.l+hit,out.l+Bar+hit,Beat*sizeof(float)));
    assert(!memcmp(out.r+hit,out.r+Bar+hit,Beat*sizeof(float)));
    double whole=level(&out,hit,Bar)/level(&base,hit,Bar);
    double lift=20*log10(whole/1.469);
    assert(lift>.60 && lift<1.35);
    printf("PASS: connected short drum, beat RMS %.2fx, %+.2f dB vs 0.5.3, Q repeat and no spill\n",whole,lift);
    sprout_free(d);
    d=probe(Circle,120);
    held(d,&base,Bar,113,0);
    held(d,&out,Bar,159,1);
    const double gain[]={.75,.55,.69,.52};
    const int ticks[]={6,13,14,15};
    for(int k=0;k<4;k++){
        int at=ticks[k]*Step;
        double g=level(&out,at,at+384)/level(&base,at,at+384);
        assert(fabs(g-gain[k]*1.12201845)<.01);
    }
    // A mid-cell key press cannot retroactively use the start of beat 4.
    held(d,&out,hit+144,113,0);
    sprout_set(d,7,2);run(d,&out,hit+144,Bar,181);
    assert(same(&base,&out,0,hit+Step));
    assert(gestures(hit+Step,Bar,0)==1);
    held(d,&out,hit+Step+420,161,1);
    sprout_set(d,7,0);run(d,&out,hit+Step+420,Bar,73);
    assert(same(&base,&out,hit+Step+420+264,Bar));
    sprout_free(d);
    puts("PASS: C0 wet trim, soft-strong-soft, no half-cell launch, release during e");
}
// Measure actual rendered movement and insist that the remainder of
// each slow measure is bit-identical to the source, including silences.
static void broadMeter(int tempo,int unit,int mask,int shape,int at,int cells){
    int n=(int)ceil(6*unit*720000./tempo);
    double step=720000./tempo;
    int start=(int)ceil(at*step),end=(int)ceil((at+cells)*step);
    DSP*d=probeMeter(shape,tempo,6*unit,unit);
    if(mask)sprout_meter(d,(unit==2?1<<24:0)|(6<<8)|mask,0);
    held(d,&base,n,313,0);held(d,&out,n,127,1);
    assert(same(&base,&out,0,start));
    if(end<n)assert(same(&base,&out,end,n));
    assert(!same(&base,&out,start,end));
    if(shape==Circle && cells==4)motion(start,step*2,2,0);
    held(d,&ref,n,509,1);assert(same(&ref,&out,0,n));
    printf("PASS: %d BPM 6/%d mask %d, source %d, one answer in [%d,%d), dry elsewhere\n",
           tempo,16/unit,mask,shape,at,at+cells);
    sprout_free(d);
}
static void changingSix(void){
    DSP*d=probeMeter(Circle,60,24,4),*dry=probeMeter(Circle,60,24,4);
    for(int i=0;i<2;i++){
        DSP*s=i?d:dry;
        sprout_meter_sequence(s,3|(4<<6),0);
        sprout_set(s,7,i?2:0);sprout_reset(s);
    }
    for(int lap=0;lap<4;lap++){
        int tempo=lap<2?60:120,step=720000/tempo,n=step*24;
        if(lap==2){sprout_set(d,0,1200);sprout_set(dry,0,1200);}
        run(d,&out,0,n,113);run(dry,&base,0,n,209);
        int at=(lap&1)?4:8;
        int cells=lap<2?4:2;
        int first=at*step,last=first+cells*step;
        assert(same(&base,&out,0,first));
        assert(!same(&base,&out,first,last));
        if(lap<2)assert(same(&base,&out,last,n));
        motion(first,(cells/2)*step,2,0);
    }
    sprout_free(d);sprout_free(dry);
    puts("PASS: alternating 3+3 and 2+2+2 with Q held, 60 to 120 BPM at the bar line");
}
static void slowSix(void){
    broadMeter(40,4,9,Circle,8,4);
    broadMeter(60,4,9,Circle,8,4);
    broadMeter(60,4,0,Circle,8,4);
    broadMeter(60,4,21,Circle,4,4);
    broadMeter(73,4,9,Circle,8,4);
    broadMeter(60,4,9,Stream,9,2);
    broadMeter(60,4,21,Stream,5,2);
    broadMeter(60,4,9,SparseKick,3,2);
    broadMeter(60,4,9,Crisp,7,2);
    broadMeter(60,2,9,Circle,2,4);
    broadMeter(60,2,21,Circle,1,2);
    broadMeter(120,4,0,Circle,8,2);
    broadMeter(120,4,9,Stream,9,2);
}
static void rapidRepress(void){
    for(int bpm=60;bpm<=120;bpm+=60){
        int step=720000/bpm,n=step*24,end=8*step+step/2;
        DSP*d=probeMeter(Circle,bpm,24,4);
        held(d,&base,n,211,0);
        for(int key=0;key<2;key++){
            Take*t=key?&ref:&out;
            held(d,t,end,213,1);sprout_set(d,7,0);
            int again=end+(key?480:48);
            run(d,t,end,again,183);sprout_set(d,7,2);
            run(d,t,again,n,192);
        }
        assert(!same(&out,&base,9*step,10*step));
        assert(!same(&out,&base,10*step,11*step));
        assert(same(&out,&ref,9*step,n));
        assert(same(&out,&base,13*step,15*step));
        sprout_free(d);
    }
    puts("PASS: a 1 ms re-press launches on the same edge as 10 ms at 60 and 120 BPM in 6/4");
}
static void liveTempo(void){
    const int tempos[]={60,92,163,240};
    for(int j=0;j<4;j++)for(int index=1;index<=3;index++){
        int change=(12+index)*Step;
        double unit=720000./tempos[j];
        int end=change+(int)ceil((4-index)*unit);
        DSP*d=probe(Circle,120);
        for(int pass=0;pass<2;pass++){
            Take*t=pass?&ref:&out;
            sprout_set(d,0,1200);
            held(d,t,change,pass?509:113,1);
            sprout_set(d,0,tempos[j]*10);
            run(d,t,change,end,pass?64:257);
        }
        assert(same(&out,&ref,0,end));
        for(int cell=index;cell<4;cell++){
            int start=change+(int)ceil((cell-index)*unit);
            int stop=change+(int)ceil((cell+1-index)*unit);
            for(int i=start+8;i<stop-(cell==3?265:8);i++){
                assert((cell&1?-1:1)*velocity(i)>-.02f);
                assert(hypotf(out.l[i],out.r[i])>.001f);
            }
            assert((cell&1?-1:1)*velocity((start+stop)/2)>.25f);
        }
        sprout_free(d);
    }
    puts("PASS: live tempo changes on all three reversals keep direction, signal and block independence");
}
// Read the stereo angular velocity after the turn, independently of
// amplitude. The same source with a different fader must play the same
// gesture. Changing the single accent should change its physical reach.
static void touchResponse(void){
    const float strengths[]={.4f,1.f,2.5f};
    const int bpm[]={120,120,60},cells[]={16,16,24},hit[]={4,12,8};
    for(int z=0;z<3;z++){
        int step=720000/bpm[z],n=step*cells[z],width=z==2?step*2:step;
        int first=hit[z]*step,turn=first+(z==0?2*step:width);
        float speed[3]={0};
        for(int k=0;k<3;k++)for(int f=0;f<2;f++){
            DSP*d=probeTouch(Circle,bpm[z],cells[z],4,hit[z],strengths[k],f?.25f:1.f);
            held(d,&base,n,257,0);held(d,&out,n,79,1);held(d,&ref,n,509,1);
            assert(same(&out,&ref,0,n));
            assert(same(&base,&out,first,first+listenFrames(step)));
            if(z)motion(first,width,z==1?4:2,0);
            float peak=0;
            for(int i=turn+12;i<turn+width-270;i++){
                float v=velocity(i);
                peak=fmaxf(peak,z?-v:v);
            }
            if(!f)speed[k]=peak;
            else assert(fabsf(peak-speed[k])<.002f);
            sprout_free(d);
        }
        printf("Touch %d BPM, cell %d: %.3fx %.3fx %.3fx\n",bpm[z],hit[z],speed[0],speed[1],speed[2]);
        assert(speed[0]<speed[1]-.09f && speed[1]<speed[2]-.06f && speed[2]<2.3f);
    }
    puts("PASS: relative attack governs speed with intact downbeats, block invariance and -12 dB gain invariance");
}
// Reversals can stay grid-locked even when a soft accent displaces the
// fastest part of the hand by 20–30 ms. Track that feature separately.
// Derive it from stereo phase over 1.5 ms windows, scanned every 0.5 ms.
static int speedCrest(int at,int step){
    float peak=0;
    int crest=0;
    for(int j=at+20;j+72<at+step-265;j+=24){
        float sum=0;
        for(int i=0;i<72;i++)sum+=fabsf(velocity(j+i));
        if(sum>peak){peak=sum;crest=j+36-at;}
    }
    assert(crest>step/5 && crest<step*2/5);
    return crest;
}
static void accentPulse(void){
    const float strengths[]={.28f,.40f,1.f,2.5f};
    const int bpm[]={92,120,163,240};
    for(int z=0;z<4;z++){
        double step=720000./bpm[z];
        int worst=0;
        for(int cell=13;cell<=15;cell++){
            int crest[4]={0};
            for(int k=0;k<4;k++){
                DSP*d=probeTouch(Phrase,bpm[z],16,4,cell,strengths[k],1.f);
                held(d,&out,(int)ceil(16*step),179,1);
                crest[k]=speedCrest((int)lround(cell*step),(int)lround(step));
                sprout_free(d);
            }
            for(int k=0;k<4;k++){
                int drift=abs(crest[k]-crest[2]);
                if(drift>worst)worst=drift;
            }
        }
        assert(worst<=120);
        printf("PASS: %d BPM, inner accent displaces speed crest by at most %.2f ms\n",bpm[z],worst/48.);
    }
}
// An accent played during the phrase may reshape just that stroke.
// Listen to the phase, excluding the exit fade to a different dry signal.
static void innerTouch(void){
    const float strengths[]={0.f,.4f,1.f,2.5f};
    for(int cell=13;cell<=15;cell++){
        const int first=12*Step,at=cell*Step,end=Bar-265;
        float speed[4]={0};
        for(int k=0;k<4;k++)for(int f=0;f<2;f++){
            DSP*d=probeTouch(Phrase,120,16,4,cell,strengths[k],f?.25f:1.f);
            held(d,&out,2*Bar,79,1);held(d,&ref,2*Bar,509,1);
            assert(same(&out,&ref,0,2*Bar));
            assert(!memcmp(out.l+first,out.l+first+Bar,(Bar-first)*sizeof(float)));
            assert(!memcmp(out.r+first,out.r+first+Bar,(Bar-first)*sizeof(float)));
            motion(first,Step,4,0);
            if(!f){
                if(!k)base=out;
                assert(same(&base,&out,first,at+Step/10));
                if(cell!=15)assert(same(&base,&out,at+Step,end));
                if(k==2)assert(same(&base,&out,first,end));
            }
            // Average the inferred phase speed over 0.5 ms. A single
            // 48 kHz phase difference carries interpolation roundoff.
            float peak=0;
            for(int i=at+8;i+24<at+Step-265;i+=24){
                float sum=0;
                for(int j=0;j<24;j++)sum+=fabsf(velocity(i+j));
                peak=fmaxf(peak,sum/24);
            }
            if(!f)speed[k]=peak;
            else assert(fabsf(speed[k]-peak)<.002f);
            sprout_free(d);
        }
        printf("Live stroke %d: %.3fx %.3fx %.3fx\n",cell-11,speed[1],speed[2],speed[3]);
        assert(speed[1]<speed[2]-.12f && speed[3]>speed[2]+.12f && speed[3]<2.f);
    }
    puts("PASS: each reversal follows its own accent, no false reply, Q lock and -12 dB invariant");
}
int main(void){
    setbuf(stdout,NULL);
    accentPulse();
    innerTouch();
    touchResponse();
    rapidRepress();liveTempo();
    slowSix();changingSix();sixteenths();recordedGroups();
    ringingCue();shortPull();sparsePairs();
    gridTiming(40);gridTiming(92);gridTiming(120);gridTiming(163);gridTiming(240);
    fractionPhrases(92);fractionPhrases(163);fractionPhrases(240);
    oddPhrases(0);oddPhrases(1);
    lateKey();oneClock();accentSafety();continuousHits();
    groove(40);groove(120);groove(240);
    groups(6,9);groups(5,5);groups(5,9);groups(7,21);groups(7,37);groups(7,41);alternating();
    release();replacement();route();commonPhrase();extremes();sparseKick();gesturesAndLock();drumTiming();drumPhrases();
    return 0;
}
