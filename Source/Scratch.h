#pragma once
// One moving read head for all routed stereo sources. The write head always
// follows transport. Store the pre-fader lanes so muting one cannot replay
// an older, louder copy. Nothing downstream of the sends enters the history.
// Two beats at 40 BPM use at most 72,000 frames of history at 0.5x.
enum { ScratchSize=131072, ScratchMask=ScratchSize-1, ScratchRelease=264 };
enum { DeckLive, DeckHalf, DeckScratch };
typedef struct { Pair a,b,common,phrase; } ScratchFrame;
typedef struct {
    int head,valid,source,route,mode,fade,held,launch;
    float strength;
} ScratchMotion;
typedef struct {
    int start,end,prior,turn,extra,push,repeat,wait,sweep,again,run;
    float bend;
    int travel;
    float weight;
    int listenUntil;
    float priorTail,inflection;
} ScratchMove;
typedef struct {
    int first,candidate,cue,best,last,body,fresh;
    float peak,recent,envelope,average,anchor;
    float reference,touch;
} ScratchDrums;
// Performed accents, counted on the audible deck before the moving head.
// The count spans groups, but never carries over a bar or a meter change.
typedef struct {
    int limit,used,index,total,previous,attacks,close;
    float tail;
} ScratchPace;
typedef struct {
    int halfAge,halfLeft,groupAge,left,unit;
    int edge,scheduled,canLaunch,turn,push,repeat,opening,closing;
    int catchAt,cellStart,again,runEnd,role;
    unsigned lap,seed,theme;
    ScratchDrums drums;
    ScratchMove move;
    ScratchPace pace;
} ScratchPulse;
typedef struct {ScratchMotion motion;ScratchPulse pulse;ScratchFrame history[ScratchSize];} Scratch;
static inline Pair scratch_scale(Pair p,float g){return (Pair){p.l*g,p.r*g};}
static inline float scratch_peak(Pair p){return fmaxf(fabsf(p.l),fabsf(p.r));}
static inline Pair scratch_blend(Pair live,Pair tap,float wet){
    if(wet==1.f)return tap;
    return (Pair){live.l+(tap.l-live.l)*wet,live.r+(tap.r-live.r)*wet};
}
static inline void scratch_add(Pair*sum,Pair sample,float weight){
    sum->l+=sample.l*weight;sum->r+=sample.r*weight;
}
// Widen the linear interpolation kernel proportionally to needle speed.
// This softens aliasing on the fast push without filtering the live path.
// All four stereo pairs use the same weights; at most ten frames are read.
static inline ScratchFrame scratch_tap(const Scratch*s,int head,float back,float speed){
    float width=fminf(5.f,fmaxf(1.f,speed));
    int first=(int)fmaxf(0,ceilf(back-width));
    int last=(int)fminf(s->motion.valid-1,floorf(back+width));
    ScratchFrame tap={0};
    float total=0;
    for(int lag=first;lag<=last;lag++){
        float w=width-fabsf(back-lag);
        if(w<=0)continue;
        const ScratchFrame*p=s->history+((head-lag)&ScratchMask);
        scratch_add(&tap.a,p->a,w);scratch_add(&tap.b,p->b,w);
        scratch_add(&tap.common,p->common,w);scratch_add(&tap.phrase,p->phrase,w);
        total+=w;
    }
    float g=1.f/total;
    tap.a=scratch_scale(tap.a,g);tap.b=scratch_scale(tap.b,g);
    tap.common=scratch_scale(tap.common,g);tap.phrase=scratch_scale(tap.phrase,g);
    return tap;
}
// One variation per bar. A four-bar call, reply, displacement and
// resolution has a complementary second pass. The shape changes on
// musical boundaries, never in response to an amplitude threshold.
enum { ScratchBackbeat, ScratchLate, ScratchPair, ScratchAnticipate,
       ScratchPickup, ScratchDouble, ScratchDrag, ScratchFour, ScratchThree };
enum { ScratchRegular, ScratchLong, ScratchReply, ScratchSpace };
// The same first choices as Player.followMeter for recorded odd loops.
// A written grouping always wins. Bits are starts in denominator units.
static inline unsigned scratch_groups(int beats,unsigned mask){
    if(!(beats&1) || beats<5 || beats>15)return 0;
    if(mask>1)return mask;
    switch(beats){
        case 5:return 9;      // 3+2
        case 7:return 21;     // 2+2+3
        case 9:return 73;     // 3+3+3
        case 11:return 661;   // 2+2+3+2+2
        case 13:return 1365;  // 2+2+2+2+2+3
        case 15:return 10581; // 2+2+2+2+3+2+2
    }
    return 0;
}
// One long gesture per bar. For several equally long groups prefer the
// last one. Answer on a separate group, leaving room between gestures.
static inline int scratch_group_role(unsigned mask,int beats,int start,unsigned lap){
    int focus=0,longest=0,last=0;
    for(int i=1;i<=beats;i++)if(i==beats || (mask&(1u<<i))){
        if(i-last>=longest){longest=i-last;focus=last;}
        last=i;
    }
    if(start==focus)return ScratchLong;
    unsigned others=mask&~(1u<<focus);
    if(!others)return ScratchSpace;
    int first=__builtin_ctz(others),final=31-__builtin_clz(others);
    int response=focus==0?final:focus==last-longest?first:(lap&1u)?final:first;
    if((lap&3u)==2)response=response==final?first:final;
    return start==response?ScratchReply:ScratchSpace;
}
static inline int scratch_figure(const ScratchPulse*p,int cells){
    unsigned part=p->lap&3u,phrase=p->lap>>2;
    unsigned change=p->theme^((phrase&1u)?3u:0u)^((phrase>>1)&3u);
    if(p->role==ScratchLong && cells>=4)
        return part==1?ScratchThree:part==3?ScratchBackbeat:ScratchFour;
    if(p->role==ScratchReply)return part==3?ScratchLate:ScratchBackbeat;
    // Leave the first backbeat alone. The second answers with four
    // sixteenths, or three and a rest in the second four-bar phrase.
    if(cells>=8 && p->closing){
        if(!part)return ScratchFour;
        if(part==1 && (phrase&1u))return ScratchThree;
    }
    if(part==1 && p->closing)
        return cells>=8 && (change&1u)?ScratchPair:ScratchLate;
    if(part==2 && p->opening){
        if(cells>=8)return (change&2u)?ScratchAnticipate:ScratchPickup;
        return cells>=6?ScratchPickup:ScratchLate;
    }
    if(part==3 && p->closing)
        return (phrase&1u) || p->unit<4000 ? ScratchDrag:ScratchDouble;
    return ScratchBackbeat;
}
// Measure the actual duration, not the number printed on the tempo dial.
// Six quarter notes form a long phrase even at moderate tempos. Six
// eighths have half that duration and can keep their lighter pattern.
static inline ScratchPace scratch_pace(int beats,int unit,int span,double step){
    double beat=unit*step/SR,group=span*step/SR;
    int six=beats==6 && unit==4;
    int wide=step>=.180*SR || (six && (beat>=.60 || group>=1.72))
             || (beats==6 && unit==2 && group>=1.0);
    return (ScratchPace){.limit=wide?1:six?2:0,.previous=-1};
}
static inline void scratch_listen(ScratchPulse*p){
    ScratchPace*r=&p->pace;
    ScratchDrums*d=&p->drums;
    if(!r->limit)return;
    // A run of overlapping hits need not return to silence. Compare each
    // rise to the tail of the previous cell, not just the loudest accent.
    if(r->tail>0 && d->peak>1.65f*r->tail+.0015f)d->fresh=1;
    r->tail=d->envelope;
    if(!d->fresh || d->peak<fmaxf(.0015f,.22f*d->anchor))return;
    int hit=r->index-1;
    if(r->previous>=0 && hit-r->previous==1)r->close++;
    r->attacks++;r->previous=hit;
}
// Leave the head of each group dry. In space, follow an actual accent
// with one forward/back sweep. For a busy run prefer one short answer.
static inline void scratch_spaced(ScratchPulse*p,int at,int span,double frames,double step){
    ScratchPace*r=&p->pace;
    int left=span-at,first=r->index-at,last=first+span==r->total;
    int busy=r->close>=2 && r->close*2>=r->attacks;
    p->canLaunch=(at&1) && left>=2;
    p->turn=(int)ceil(frames);
    p->push=(int)ceil(frames+step)-p->turn;
    p->again=0;
    if(!at || left<2 || p->move.end || r->used>=r->limit)return;
    // Vary which group answers, without filling every gap in a 2+2+2.
    // Q holds the phrase index. A silent group spends nothing.
    if(r->used && (!last || busy || r->attacks<3))return;
    if(r->limit==1 && (p->lap&3u)==1 && !last)return;
    if(p->role==ScratchSpace && !last)return;
    int offset=span-4;
    if(span>=12 && (p->lap&3u)==2)offset=span-8;
    if(offset<0)offset=0;
    if(at==offset && !busy && left>=4){
        // Two directions, no extra flick. The longer movement still
        // fits the 40 BPM history and ends before the next group.
        int width=r->limit==1?2:1;
        int edge=(int)ceil(frames+(width-1)*step);
        int end=(int)ceil(frames+(2*width-1)*step);
        int listen=(int)fmin(1344,lround(.40*edge));
        p->cellStart=p->groupAge;p->catchAt=p->cellStart+listen;
        p->turn=edge-listen;p->push=end-edge;
        p->runEnd=p->cellStart+end;
        return;
    }
    // A single isolated group accent can answer on the following beat.
    // Avoid fetching a distant tail when the player has left a rest.
    int isolated=at>=3 && r->previous==r->index-3 && p->drums.peak<.10f*p->drums.anchor;
    if((at&1) && (at==offset+1 || isolated))
        p->scheduled=1;
}
// A tempo edit can land inside a connected phrase. At each reversal the
// read head is at rest, so the remaining strokes can adopt the new clock
// without moving the cue, replaying the attack or jumping in the buffer.
static inline void scratch_retime(ScratchPulse*p,int width,double frames,double step){
    ScratchMove*m=&p->move;
    if(!m->run || p->groupAge>=m->end)return;
    // A second key press may already have shortened this move to a fade.
    if(m->end-m->start!=m->turn+m->push+m->again+m->sweep)return;
    int elapsed=p->groupAge-m->start-m->turn;
    int next=elapsed==0?0:elapsed==m->push?1:elapsed==m->push+m->again?2:-1;
    if(next<0 || next>m->repeat)return;
    int *lengths[]={&m->push,&m->again,&m->sweep};
    int prior=0;
    for(int i=next;i<=m->repeat;i++){
        int stop=(int)ceil(frames+((i-next+1)*width-1)*step);
        *lengths[i]=stop-prior;
        prior=stop;
    }
    m->end=p->groupAge+prior;
}
static inline void scratch_commit(ScratchDrums*d);
// The moving head has two separate coordinates. The transport tells us
// WHEN to turn. A loud drum onset tells us WHICH frame to turn back to.
// No amplitude threshold can move, cancel or restart an armed stroke.
static inline void scratch_tick(ScratchPulse*p,int at,int span,int half,int remain,
                                int stroke,double frames,double step,int role){
    int left=span-at,lead=stroke?stroke/4:1;
    if(!at){
        // Keep the local dynamic context across groups, never the old cue.
        // A new measure starts neutral, including the first pass under Q.
        if(p->pace.index)scratch_commit(&p->drums);
        float reference=p->pace.index?p->drums.reference:0;
        *p=(ScratchPulse){.lap=p->lap,.seed=p->seed,.theme=p->theme,.halfAge=p->halfAge,
                          .role=role,.pace=p->pace,.drums.reference=reference};
    }
    else if(lead==1)scratch_retime(p,p->pace.limit==1?2:1,frames,step);
    if(!half)p->halfAge=0;
    p->left=(int)ceil(frames+(left-1)*step);
    p->halfLeft=(int)ceil(frames+(remain-1)*step);
    p->unit=(int)lround(lead*step);
    p->edge=!(at%lead);
    p->scheduled=0;
    if(p->edge)p->repeat=p->catchAt=0;
    if(p->pace.limit){
        if(at)scratch_listen(p);
        else p->pace.tail=0;
        scratch_spaced(p,at,span,frames,step);
        return;
    }
    p->canLaunch=left>=2*lead && at>=lead && at%(4*lead)!=0;
    if(!p->edge || left<2*lead)return;
    int cells=span/lead,figure=scratch_figure(p,cells);
    // An odd group of three eighths has six cells. Start on its accent
    // and free the last eighth for the approach to the next group.
    int launch=role==ScratchLong && cells<=6 ? !at:left==4*lead;
    if((figure==ScratchFour || figure==ScratchThree) && launch){
        // The live transient is the beginning of the first push.
        // Derive every change of direction from the fractional clock.
        int first=(int)ceil(frames+(lead-1)*step);
        int second=(int)ceil(frames+(2*lead-1)*step);
        int third=(int)ceil(frames+(3*lead-1)*step);
        int listen=(int)fmin(1344,lround(.40*first));
        p->cellStart=p->groupAge;
        p->catchAt=p->cellStart+listen;
        p->turn=first-listen;p->push=second-first;p->again=third-second;
        p->repeat=figure==ScratchFour?2:1;
        p->runEnd=p->cellStart+(figure==ScratchFour?(int)ceil(frames+(4*lead-1)*step):third);
        return;
    }
    if(!at)return;
    // Count from this group's actual end. A pickup in a two-beat group
    // finishes before the snare. In short groups the head always plays
    // first and a two-stroke reply is reduced to a single late push.
    int target=3;
    if(figure==ScratchLate)target=2;
    if(figure==ScratchAnticipate)target=6;
    if(figure==ScratchPickup)target=cells>=8?7:5;
    p->scheduled=left==target*lead || (figure==ScratchPair && left==7*lead);
    // If the pickup fell in silence, still answer a real backbeat.
    if(target>3 && left==3*lead && !p->move.end)p->scheduled=1;
    if(role==ScratchSpace)p->scheduled=0;
    p->repeat=p->scheduled && figure==ScratchDouble;
    int pull=p->scheduled && figure==ScratchDrag?2*lead:lead;
    p->turn=(int)ceil(frames+(pull-1)*step);
    p->push=(int)ceil(frames+(pull+lead-1)*step)-p->turn;
    p->again=0;
}
static inline float scratch_ease(float x){
    x=fmaxf(0,fminf(1,x));return x*x*(3.f-2.f*x);
}
static inline float scratch_touch(float peak,float ref){
    float change=ref>0?(peak-ref)/(peak+ref):0;
    return copysignf(scratch_ease((fabsf(change)-.055f)/.44f),change);
}
// Track the attack before the loudest part of each cell. Do not aim
// at the peak itself: that would remove the crack of a snare. Prefer
// a recent hit but keep a good cue through a rest in the same group.
static inline void scratch_mark(ScratchDrums*d,int now,float peak){
    if(peak>.0005f){
        if(!d->first)d->first=now+1;
        if(peak>.001f+1.72f*d->average && d->envelope<=d->average*1.18f+.001f)
            d->candidate=now+1;
        if(peak>d->peak){
            d->peak=peak;
            d->cue=(d->candidate?d->candidate:d->first)-1;
            d->fresh=d->candidate!=0;
        }
        if(peak>.12f*d->peak)d->last=now;
    }
    d->envelope=fmaxf(peak,d->envelope*.998f);
    d->average+=.004f*(d->envelope-d->average);
}
static inline void scratch_commit(ScratchDrums*d){
    // A decay that extends over a subdivision is not an onset. Hold
    // the real strike across the tail. Only give a continuous, nearly
    // constant source a fresh grid reference in the absence of a rise.
    int steady=d->anchor>0 && d->peak>=.985f*d->anchor;
    // An audible new attack may be much softer than the previous hit.
    // Let it own the cue rather than scratching the old accent a second time.
    float floor=d->fresh ? .16f:.74f;
    if(d->first && (d->fresh || !d->anchor || steady) && d->peak>d->recent*floor){
        // Compare against the preceding strokes on the audible deck. Small
        // level fluctuations stay neutral. Very loud hits have bounded
        // influence, and silence or a dying tail cannot shift the baseline.
        if(d->fresh || !d->anchor){
            float ref=d->reference;
            d->touch=scratch_touch(d->peak,ref);
            d->reference=ref>0?ref+.36f*(fminf(d->peak,ref*2.f)-ref):d->peak;
        }else d->touch=0;
        d->best=d->cue;d->anchor=d->recent=d->peak;
        d->body=d->last-d->cue+1;
    }else d->recent*=.74f;
    d->peak=0;d->first=d->candidate=d->fresh=0;
}
static inline int scratch_start(ScratchPulse*p,const ScratchDrums*d,int now,int run){
    if(d->recent<.0005f || p->turn<480 || p->push<480)return 0;
    // A live pickup a full beat earlier must not consume the snare.
    if(p->move.end && (!p->scheduled || now-p->move.start<4*p->unit-3))return 0;
    int reach=now-d->best;
    if(p->pace.limit && (p->pace.used>=p->pace.limit || reach>4*p->unit+8))return 0;
    int repeats=(p->repeat?p->push:0)+(p->repeat>1?p->again:0);
    if(reach<1 || reach+p->turn+repeats+256>=ScratchSize)return 0;
    // A short pickup is allowed to bend back from the live head. If
    // the most recent cell was a rest, cue an older hit with a crossfade.
    int prior=reach<p->unit?reach:p->unit;
    // A second accent needs a new drum. A lone stroke in a sparse
    // pair must not be replayed again just because the motif allows it.
    if(p->move.end && d->best<p->move.start)return 0;
    if(p->pace.limit)p->pace.used++;
    int repeat=p->repeat;
    int end=now+(repeat?p->left:p->turn+p->push);
    if(run)end=p->runEnd;
    if(end>now+p->left)end=now+p->left;
    float bend=3.15f+.16f*((p->seed>>3)&3u)+(p->closing?.35f:0);
    // Change the hand's excursion, not the gain or the beat. On single
    // pushes both endpoints still line up at 1x. Keep the release forward.
    bend*=1.f+(d->touch<0?.43f:.17f)*d->touch;
    if(run){
        // A dying transient needs a shorter reach than a sustained tone.
        // Keep both turns on the ringing part of the same stroke.
        float tail=d->envelope/fmaxf(.0005f,d->anchor);
        float sustain=scratch_ease((tail-.34f)/.42f);
        if(d->body<reach*.86f)sustain=0;
        int near=(int)fminf(reach,.38f*d->body);
        int from=near+(int)lroundf((reach-near)*sustain);
        int space=(int)fmaxf(24,.80f*d->body-near);
        // Short drums stay on their body. Even the strongest sustained
        // cue never reads ahead of the live head during the first push.
        float depthScale=1.f+.32f*d->touch;
        int travel=from+(int)lroundf((space+(.655f*p->turn-space)*sustain)*depthScale);
        float depth=(float)travel/p->push;
        float shortHit=scratch_ease((.50f-depth)/.25f);
        float weight=(1.f-(repeat==2?.36f:.24f)*shortHit)*fminf(1.f,sqrtf(depth/.38f));
        // A zero-speed turn on each grid edge. No intervening re-cue,
        // extra backward pass or crossfader cut.
        p->move=(ScratchMove){now,end,from,p->turn,reach-from,p->push,
            repeat,0,repeat==2?end-now-p->turn-p->push-p->again:0,p->again,1,bend,travel,weight,0,0,0};
        return 1;
    }
    // Let a short drum finish first, then pull through the part of the
    // stroke with real energy. Lengthen this audible return with a
    // slow hand, not with a trip across the silence after the drum.
    int wait=0,sweep=p->push;
    if(d->body>=96 && d->body<prior*.82f){
        prior=d->body;
        wait=(int)fmaxf(0,p->turn-(2*prior+216));
        sweep=(int)fminf(p->push,fmaxf(480,prior));
    }
    p->move=(ScratchMove){now,end,prior,p->turn,reach-prior,p->push,repeat,wait,sweep,0,0,bend,0,1.f,0,0,0};
    return 1;
}
// One uninterrupted excursion per sixteenth: forward, backward, forward,
// backward. The head changes direction at rest, but the fader stays open.
// Shoulder the velocity toward the start of a stroke for a crisp attack.
static inline float scratch_alternate(const ScratchMove*m,int age,float*speed,float*gain){
    float pos,v;
    if(age<m->turn){
        float x=(float)age/m->turn,y=1.f-x;
        float distance=m->travel-m->prior;
        if(distance>(2.f/3.f)*m->turn){
            // A longer push must not overtake the recorder. Interpolate
            // velocity curves 1-x² and 1-x⁷: both start at live speed,
            // end at rest and stay entirely within the recorded region.
            float mix=(distance/m->turn-2.f/3.f)*(24.f/5.f);
            float x2=x*x,x7=x2*x2*x2*x;
            pos=m->prior+age*(1.f-(1.f-mix)*x2/3.f-mix*x7/8.f);
            v=1.f-(1.f-mix)*x2-mix*x7;
        }else{
            float entry=fminf(1.f,2.75f*distance/m->turn);
            pos=m->prior+distance*scratch_ease(x)+entry*age*y*y;
            v=6.f*x*y*distance/m->turn+entry*y*(1.f-3.f*x);
        }
    }else{
        int t=age-m->turn,width=m->push,forward=0;
        if(t>=width){
            t-=width;width=m->again;forward=1;
            if(t>=width){
                t-=width;width=m->sweep;
                forward=0;
            }
        }
        float x=(float)t/width,rate=1.f;
        float tilt=forward?.66f:.48f;
        float q=x+tilt*x*(1.f-x);
        float u=scratch_ease(q);
        if(m->inflection!=0.f && age-t<=m->listenUntil && u>.10f){
            // Pressure changes speed, not the time of the speed crest.
            // Shape distance *after* the normal hand curve. Both crests
            // fall inside the constant-rate window (19–46% of travel).
            // At 12% of stroke time the detector has finished listening
            // and neither direction has travelled 10% of the distance.
            float k=m->inflection;
            if(u<.19f){
                float y=(u-.10f)/.09f;
                rate+=k*y*(2.f-y);
                u+=k*.09f*y*y*(1.f-y/3.f);
            }else{
                // Return the borrowed distance before reversing, with a
                // continuous positive derivative. Never move the turn.
                float y=fmaxf(0.f,(u-.46f)/.54f);
                float window=1.f-y*y;
                rate+=k*(window-2.f*y*(u-.13f)/.54f);
                u+=k*(u-.13f)*window;
            }
        }
        // A remapped meter can crossfade out the previous slice during
        // the first 2 ms. Do not dwell in that splice at the low turn.
        float close=fminf(144.f,.06f*m->travel);
        float span=m->travel-close;
        pos=forward?close+span*u:m->travel-span*u;
        v=6.f*q*(1.f-q)*(1.f+tilt*(1.f-2.f*x))*span/width*rate;
    }
    *speed=fabsf(v);
    *gain=1.f;
    return m->extra+m->prior+age-pos;
}
// A vinyl pull passes over the drum head in reverse and crosses it
// going forward exactly on the transport edge. The very short overshoot
// puts the zero-speed reversal just BEFORE that edge. Both channels and
// all routed lanes use one continuous head, including on a double.
static inline float scratch_path(const ScratchMove*m,int age,float*speed,float*gain){
    if(m->run)return scratch_alternate(m,age,speed,gain);
    float span=m->prior+m->turn;
    if(age<m->turn){
        float pull=m->turn-m->wait;
        float edge=fminf(108.f,.06f*pull),length=pull-2*edge;
        float pos,v,t=age-m->wait;
        if(t<length){
            // A detached short tail starts at rest. A live drum
            // enters at 1x. Both cross the cue at -1x on the way back.
            float x=t/length,start=m->wait?0.f:1.f;
            pos=m->prior*(1.f-scratch_ease(x))+length*x*(1.f-x)*(start+(1.f-start)*x);
            v=start*(1.f-2.f*x)+(1.f-start)*x*(2.f-3.f*x)-6.f*(m->prior/length)*x*(1.f-x);
        }else{
            float z=t-length;
            pos=z*(.5f*z/edge-1.f);
            v=z/edge-1.f;
        }
        *speed=fabsf(v);
        *gain=scratch_ease(*speed*3.4f);
        return m->extra+m->prior+age-pos;
    }
    float t=age-m->turn;
    int repeats=m->repeat?m->push:0;
    if(t<repeats){
        float edge=fminf(108.f,.06f*m->push),length=m->push-2*edge;
        float x=fminf(1,t/length),bow=x*(1.f-x);
        float pos=length*bow*(1.f+3.f*bow);
        float v=(1.f-2.f*x)*(1.f+6.f*bow);
        if(m->sweep<m->push){
            // Short strokes need a smaller flick. Keep both passes on
            // the recorded body, with unchanged 1x entry and exit speed.
            float scale=fmaxf(0.f,length/(.72f*m->prior)-4.f);
            float den=1.f+scale*bow;
            pos=length*bow/den;
            v=(1.f-2.f*x)/(den*den);
        }
        if(t>=length){
            float z=t-length;
            pos=z*(.5f*z/edge-1.f);
            v=z/edge-1.f;
        }
        *speed=fabsf(v);
        *gain=scratch_ease(*speed*4.f);
        return m->extra+span+t-pos;
    }
    t-=repeats;
    // Integrate a fast push and a slow release. The head covers exactly
    // one cell before returning to 1x: it cannot drag a later hit early.
    float x=fminf(1,t/m->sweep),bow=x*(1.f-x),side=1.f-2*x;
    // Shift the fastest part towards the attack, before the drum
    // decays. Its integral stays exactly one cell, ending at 1x.
    *speed=1.f+2.f*m->bend*bow*(side+.22f*(side*side-bow));
    return m->extra+span+repeats-m->bend*m->sweep*bow*bow*(1.f+.22f*side);
}
// Trim only the moving head. Leave the attack and the dry mix intact.
// Settle each new level at the turn, before the next forward crossing.
static inline float scratch_level(const ScratchMove*m,int age){
    float level=.75f;
    int t=age-m->turn;
    if(m->run){
        level=.55f+.14f*scratch_ease((float)t/m->push);
        if(m->repeat==2)level-=.17f*scratch_ease((float)(t-m->push)/m->again);
        // A very short transient stretched over several turns can
        // accumulate more energy than a sustained stroke. Ease off only
        // when the captured body ends well before the first turnaround.
        level*=m->weight;
    }else if(m->repeat){
        level=.70f-.11f*scratch_ease((float)t/m->push);
    }
    level*=1.12201845f; // +1 dB for C10 only
    return 1.f+(level-1.f)*scratch_ease((float)(age-m->wait)/ScratchRelease);
}
static inline int scratch_read(Scratch*s,ScratchFrame*frame,int source,int route,int desired,
                               int amount,float peak){
    ScratchMotion*m=&s->motion;
    ScratchPulse*p=&s->pulse;
    if(m->source!=source || m->route!=route){
        if(m->source!=source)*m=(ScratchMotion){.source=source};
        m->route=route;m->mode=m->fade=0;
        p->move=(ScratchMove){0};
        p->drums=(ScratchDrums){0};
        // A new route on the group downbeat starts with clean history
        // but can still capture this first attack.
        if(!p->edge || p->cellStart!=p->groupAge)p->catchAt=0;
    }
    int head=m->head;
    s->history[head]=*frame;
    m->head=(head+1)&ScratchMask;
    if(m->valid<ScratchSize-1)m->valid++;
    if(!amount)desired=DeckLive;
    int now=p->groupAge,held=desired==DeckScratch;
    if(held && !m->held){
        // Mid-performance presses get the next available full stroke,
        // never a pre-running half gesture. The main pulse keeps going.
        m->launch=m->valid>1;
        if(!m->fade || m->mode!=DeckScratch || now>=p->move.end)
            p->move=(ScratchMove){0};
        else if(p->move.end>now+ScratchRelease)p->move.end=now+ScratchRelease;
        p->lap=0;p->theme=(p->seed>>14)&3u;p->pace.used=0;
        if(!p->catchAt)p->repeat=0;
    }
    if(!held && m->held)p->lap=0;
    if(!held)p->catchAt=0;
    m->held=held;
    // A fresh key press owns the next free grid edge. Keep the old hand
    // only for its release ramp: retaining its end marker also retains
    // its four-cell cooldown and can defer the new press by a full beat.
    if(m->launch && p->move.end && now>=p->move.end)p->move=(ScratchMove){0};
    if(p->edge){
        p->edge=0;
        scratch_commit(&p->drums);
        ScratchMove*run=&p->move;
        if(run->run && run->repeat && now<run->end){
            // Listen after each turn, independently of the head reading
            // back the first drum. Leave the broad two-stroke answer alone.
            int elapsed=now-run->start-run->turn;
            if(!elapsed || elapsed==run->push || elapsed==run->push+run->again){
                run->inflection=0;
                run->priorTail=p->drums.envelope;
                run->listenUntil=now-run->start+(int)fminf(864.f,.12f*p->unit);
            }
        }
        if(held && (p->scheduled || (m->launch && p->canLaunch)) && scratch_start(p,&p->drums,now,0))
            m->launch=0;
    }
    ScratchMove*run=&p->move;
    if(run->listenUntil && now==run->start+run->listenUntil && now<run->end){
        const ScratchDrums*d=&p->drums;
        if((d->fresh || d->peak>1.65f*run->priorTail) && d->peak>fmaxf(.001f,.12f*d->reference))
            run->inflection=.118f*scratch_touch(d->peak,d->reference);
    }
    if(p->catchAt && now==p->catchAt){
        // A snapshot keeps the real detector listening for the entire
        // cell. If the beat is empty or late, keep the normal '&' reply.
        ScratchDrums d=p->drums;
        // An audible sustained stroke can be swept in place, but must
        // never be counted as another onset when estimating the groove.
        if(p->pace.limit && d.first && d.peak>fmaxf(.25f*d.anchor,.88f*p->pace.tail))
            d.anchor=d.recent=0;
        scratch_commit(&d);
        // A tiny detached drum cannot sustain a slow quarter-note sweep.
        // Let the next eighth-note edge play the short reply instead.
        int shortHit=p->pace.limit && d.envelope<.33f*d.anchor && d.body<.15f*p->push;
        if(!shortHit && d.body>=96 && d.best>=p->cellStart && now-d.best>=480 && scratch_start(p,&d,now,1))
            m->launch=0;
        p->catchAt=0;
    }
    scratch_mark(&p->drums,now,peak);
    int half=p->halfAge++;
    p->groupAge++;
    int left=p->left--,halfLeft=p->halfLeft--;
    // A key switch fades the old head out first. Neither the trigger
    // frame nor the driver's buffer length can move a musical boundary.
    if(m->mode!=desired && m->fade>0){
        m->fade--;
    }else{
        m->mode=desired;
        if(!desired)return 0;
        m->strength=amount*.01f;
        if(m->fade<ScratchRelease)m->fade++;
    }
    if(!m->fade)return 0;
    float speed,back,gain=1.f,wet=m->strength*scratch_ease((float)m->fade/ScratchRelease);
    if(m->mode==DeckHalf){
        back=half*.5f;speed=.5f;
        wet*=scratch_ease((halfLeft-1.f)/ScratchRelease);
    }else{
        const ScratchMove*move=&p->move;
        if(now<move->start+move->wait || now>=move->end)return 0;
        int age=now-move->start;
        if(move->end-now<left)left=move->end-now;
        back=scratch_path(move,age,&speed,&gain);
        gain*=scratch_level(move,age);
        if(move->extra)wet*=scratch_ease((float)(age-move->wait)/ScratchRelease);
        wet*=scratch_ease((left-1.f)/ScratchRelease);
    }
    // A pickup can return to the first frame of a new bar. Fade the
    // tiny overshoot at the cue boundary rather than splicing in a
    // fragment of the previous bar, including after a history wrap.
    int oldest=now<m->valid-1?now:m->valid-1;
    if(m->mode==DeckScratch && back>oldest){
        float over=back-oldest;
        gain*=1.f-scratch_ease(over/48.f);
        back=oldest;
    }
    if(wet<=0 || back<=0 || back>m->valid-1)return 0;
    ScratchFrame tap=scratch_tap(s,head,back,speed);
    if(gain!=1.f){
        tap.a=scratch_scale(tap.a,gain);tap.b=scratch_scale(tap.b,gain);
        tap.common=scratch_scale(tap.common,gain);tap.phrase=scratch_scale(tap.phrase,gain);
    }
    if(route&RouteA)frame->a=scratch_blend(frame->a,tap.a,wet);
    if(route&RouteB)frame->b=scratch_blend(frame->b,tap.b,wet);
    if(route==RouteBoth){
        frame->common=scratch_blend(frame->common,tap.common,wet);
        frame->phrase=scratch_blend(frame->phrase,tap.phrase,wet);
    }
    return 1;
}
