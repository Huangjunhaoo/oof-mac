#pragma once

// The two histories are committed together BEFORE scheduling either track.
// Each entry describes one finished sixteenth. No look-ahead into a partner's
// decisions and no preference for the lane rendered first.
static PlayedStep heard_step(const Clip*c,float gain){
    if(!c->audible || gain<=0)return (PlayedStep){0};
    const Timbre t=c->timbre;
    float body=fminf(1.f,c->rms/(c->peak+.00001f)*3.f);
    float edge=.65f+.23f*t.focus+.12f*(c->map.n>0);
    float force=(.28f+.50f*c->weight+.22f*body)*edge;
    // Quiet fragments (often a continuation of the previous stroke)
    // carry less rhythmic information than an attack of the same colour.
    float presence=fminf(1.f,c->peak*15.f);
    return (PlayedStep){force*presence*gain,t.low*t.confidence,t.high*t.confidence};
}
static void remember_theme(DrumHistory*);
static void listen_finish(DSP*d){
    DrumHistory*h=&d->heard;
    h->period=h->nextPeriod;h->bar=h->nextBar;h->group=h->nextGroup;
    int silent=!d->idx || !plays_rhythm(d) || !d->v[1] || !h->period;
    if(h->nextReset || silent){
        h->size=h->finished=0;h->last=0;
        h->themeCount=h->themeHead=0;
        if(silent)return;
    }
    PlayedStep note=h->pending;
    if(d->v[11] || d->cookCount){
        // One-shots and Quick Cook can put many hits inside one step.
        // Reuse the real stereo dry envelope, before the wet sends.
        const Step*s=&d->phrase.observed;
        float peak=0,edge=0,rise=0,last=h->last;
        for(int i=0;i*BinFrames<s->span && i<MaxBins;i++){
            const Bin b=s->bin[i];
            rise=fmaxf(rise,b.peak-last);
            last=b.peak;
            edge=fmaxf(edge,b.edge);
            peak=fmaxf(peak,b.peak);
        }
        h->last=last;
        float bright=fminf(1.f,edge/(.0001f+peak)*1.6f);
        float strength=fminf(1.f,peak*2.f+4.f*rise);
        note=(PlayedStep){strength,.45f*(1.f-bright),bright};
    }
    h->measureStart[h->head]=(unsigned char)h->nextStart;
    h->clock++;
    h->ring[h->head]=note;
    h->head=(h->head+1)%ListenSteps;
    if(h->size<ListenSteps)h->size++;
    h->edge=d->gridTick+d->ticks;
    h->ticks=d->ticks;
    h->position=d->patternIndex;
    h->finished=h->nextStart?1:h->finished+1;
    if(h->bar>=3 && h->bar<=BarSteps && h->finished==h->bar && h->size>=h->bar &&
       h->measureStart[(h->head+ListenSteps-h->bar)%ListenSteps])remember_theme(h);
}
static PlayedStep past_step(const DrumHistory*h,int age){
    if(age<1 || age>h->size)return (PlayedStep){0};
    return h->ring[(h->head+ListenSteps-age)%ListenSteps];
}

// Index a completed partner cycle in actual musical time. The other
// deck can be halfway through a slower step. A nearby stroke counts less
// than an exact unison and a distant one leaves the whole opening free.
static int peer_age(const DSP*d,const DrumHistory*h,int i,int period,float*weight){
    int step=h->ticks;
    int64_t rel=d->gridTick-h->edge+(int64_t)i*d->ticks;
    int64_t near=rel>=0?(rel+step/2)/step:-((-rel+step/2)/step);
    int delta=(int)llabs(rel-near*step);
    int width=d->ticks<step?d->ticks:step;
    *weight=fmaxf(0.f,1.f-2.f*delta/width);
    return period-(int)((near%period+period)%period);
}

// Look for a contrast between groups, not just a loud stroke. Use the
// shared tick grid for unlike meters, and only committed history.
// A steady cymbal or sustained sweep must not force both lanes to duck.
static float jazz_activity(const DSP*d,const DrumHistory*h,int first,int last){
    // The extended ring is for delayed quotes only. Preserve the
    // original two-maximum-bar horizon for immediate predictions.
    int period=h->period;
    if(period>h->size || period>2*BarSteps)period=h->bar;
    if(period<4 || period>h->size || last<=first)return -1.f;
    float top=0;
    for(int age=1;age<=period;age++)top=fmaxf(top,past_step(h,age).power);
    if(top<.05f)return -1.f;
    float sum=0;
    for(int j=first;j<last;j++){
        float weight;
        int age=peer_age(d,h,j,period,&weight);
        float power=past_step(h,age).power;
        if(age+period<=h->size && age+period<=2*BarSteps)
            power=.8f*power+.2f*fminf(1.3f*power,past_step(h,age+period).power);
        sum+=weight*fminf(1.f,power/(.74f*top));
    }
    return sum/(last-first);
}
static unsigned jazz_exchange(const DSP*d,const DSP*peer,FormSpan span,
                              int at,int i,unsigned fallback){
    int zone=form_zone(at+i,span);
    int end=i+1,bar=d->phrase.beats*d->phrase.unit;
    while(end<bar && at+end<span.length && form_zone(at+end,span)==zone)end++;
    int n=end-i;
    if(n<2)return fallback;
    const DrumHistory*h=&peer->heard;
    float now=jazz_activity(d,h,i,end);
    if(now<0)return fallback;
    int window=n<8?n:8;
    float before=jazz_activity(d,h,i-window,i);
    float after=jazz_activity(d,h,end,end+window);
    float contrast=.43f-.0023f*d->v[3];
    if(now>.54f && now-fminf(before,after)>contrast){
        // In unison keep the existing lead. With a fixed partner the
        // evolving lane is the only one able to make space.
        if(dialogue(peer) && fallback==VoiceAnswer &&
           jazz_activity(d,&d->heard,i,end)>.54f)return fallback;
        return VoiceYield;
    }
    if(now<.40f){
        // Prefer the first opening after a phrase. Don't fill a long
        // silence twice or talk over the start of the next call.
        if(before-now>contrast)return VoiceAnswer;
        if(before<.4f && (after-now>contrast ||
           jazz_activity(d,h,i-2*window,i-window)-before>contrast))return VoiceYield;
    }
    return fallback;
}

// Current backing pattern at performance time (not a recording's original
// slot). The basic stroke is kept separately from temporary C / A gestures.
// Recorded strength, colour, density, shuffle, S and accent are all audible
// here. Toggling an effect cannot feed wet echoes back into the composition.
static inline float stroke_presence(SlicePlan p){
    if(p.twice==RisingThree || p.twice==DragLead)return 1.23f;
    return p.twice?1.14f:1.f-.24f*p.damp;
}
static void listen_stroke(DSP*d,BarGrid grid,int index,unsigned seed,unsigned stamp,
                          int compare,int bend,int play,int which,float gain,float trim,FormSpan form,unsigned roles,SlicePlan played){
    DrumHistory*h=&d->heard;
    float accent=d->groupTarget;
    if(compare || bend){
        int wait=0;
        SlicePlan base=plan_slice(d,grid,index,seed,0,0,-1,stamp,&h->prior,&wait,form,roles);
        played=base;
        play=base.play;
        which=base.which;
        accent=grid_gain(d,grid,index);
        int slot=d->v[15];
        if(slot==SourceAccent)accent*=accent_limit(d->accent.natural[which],accent);
        else if(profile_slot(slot) && d->groove[slot].n)
            accent*=loop_accent(d,index,slot,d->groove+slot);
        gain=loop_touch(grid,index,form_span(d,grid,d->activePlan,d->patternIndex),stamp,
                        seed,d->stepFrames,.01*d->v[4],base.protect).gain*base.shape;
        trim=base.shuffle?borrow_trim(d,grid,index,which):0;
        if(play && d->phrase.thin && !spare(d,index,slot,d->phrase.thin))play=0;
    }else h->prior=d->priorSource;
    h->pending=play?heard_step(d->s+which,accent*gain*(1.f-trim)*stroke_presence(played)):(PlayedStep){0};
}

typedef struct {PlayedStep hit;float reply;} Invitation;
#include "ReplyMemory.h"
// Preserve the sixteenth clock across unequal meters. In 7/8 against 4/4,
// the next expected hit drifts by two sixteenths, never a stretched bar.
// Use a completed cycle where available; fall back to the last bar of a
// longer recording until the full cycle has been heard.
static int invitation(const DSP*d,const DrumHistory*h,Invitation*line,int n,int unit,uint64_t open){
    // The extended ring is for delayed quotes only. Preserve the
    // original two-maximum-bar horizon for immediate predictions.
    int period=h->period;
    if(period>h->size || period>2*BarSteps)period=h->bar;
    if(period<1 || period>h->size || n<=0 || n>BarSteps)return 0;
    float top=0,bottom=1.e5f;
    for(int i=0;i<n;i++){
        float weight;
        int age=peer_age(d,h,i,period,&weight);
        PlayedStep a=past_step(h,age);
        if(age+period<=h->size && age+period<=2*BarSteps){
            // Repeated syncopations have more weight than a one-off fill.
            float prior=past_step(h,age+period).power;
            a.power=.80f*a.power+.20f*fminf(prior,1.3f*a.power);
        }
        a.power*=weight;
        line[i]=(Invitation){a,0};
        top=fmaxf(top,a.power);
        bottom=fminf(bottom,a.power);
    }
    if(top<.025f)return 0;
    float scale=1.f/fmaxf(.16f,top);
    for(int i=0;i<n;i++)line[i].hit.power*=scale;

    // Remember the spacing and relative accents of the most recent short
    // figure. Place the intact shape into a gap using the responder's own
    // kit. No mirroring of PCM, rotation, added triggers or tempo changes.
    int span=h->group;
    if(span>8)span=8;
    if(span>n)span=n;
    if(span<3 || span>h->size)return 1;
    float ask[8]={0},peak=0;
    for(int i=0;i<span;i++){
        ask[i]=past_step(h,span-i).power;
        peak=fmaxf(peak,ask[i]);
    }
    if(peak<.05f)return 1;
    int first=span,last=0,count=0;
    for(int i=0;i<span;i++){
        if(ask[i]<.49f*peak)ask[i]=0;
        else{
            if(!count)first=i;
            last=i;count++;
            ask[i]/=peak;
        }
    }
    if(count<2 || count==span || count>4 || top-bottom<.05f)return 1;
    // Keep the whole figure if possible. If a four-slot ending has
    // room for only the final two taps, keep their distance unchanged.
    while(count>=2){
        float best=.16f*count;
        int pos=-1;
        for(int at=1;at+last-first<n;at++){
            float value=0;
            for(int j=first;j<=last;j++){
                int k=at+j-first;
                if(!(open&(UINT64_C(1)<<k))){value=0;break;}
                float space=1.f-line[k].hit.power;
                value+=ask[j]*(space-.46f+(k%unit?.09f:0));
            }
            if(value>best){best=value;pos=at;}
        }
        if(pos>=0){
            for(int j=first;j<=last;j++)
                line[pos+j-first].reply=ask[j]>0?ask[j]:-.32f;
            break;
        }
        do{first++;}while(first<last && !ask[first]);
        count--;
    }
    return 1;
}

// Check only the end of this measure. At most one pass through a
// changing meter, even if the two full patterns take hours to realign.
// Read the last committed signature, not whichever lane ran first.
static int peer_downbeat(const DSP*peer,int64_t target){
    const DrumHistory*h=&peer->heard;
    if(!h->size || h->ticks<=0 || h->bar<=0 || h->finished>h->bar)return 0;
    int64_t distance=target-h->edge;
    if(distance<0 || distance%h->ticks)return 0;
    distance=distance/h->ticks-(h->bar-h->finished);
    if(distance<=0)return !distance;
    uint64_t plan=peer->activePlan;
    if(!is_pattern(plan))return !(distance%h->bar);
    int n=pattern_count(plan);
    if(!n || !h->period)return 0;
    distance%=h->period;
    for(int j=1;distance>0 && j<=n;j++){
        int sig=peer->meterBook[meter_id(plan,(h->position+j)%n)];
        distance-=sig_beats(sig)*sig_unit(sig);
    }
    return distance==0;
}

typedef struct {int space,build,land,bass;float depth;} DuetCue;
static DuetCue duet_cue(const DSP*d,const DSP*peer,BarGrid grid,int index,int n,const Invitation*line){
    const DrumHistory*h=&peer->heard;
    DuetCue c={0};
    if(!h->size || d->v[3]<20 || !d->heard.size || d->cookCount ||
       (d->freeFrames && !d->v[MeterActive]) || (peer->freeFrames && !peer->v[MeterActive]))return c;
    c.depth=depth_between(.01f*d->v[3],.19f,.93f);
    int64_t end=d->gridTick+(int64_t)n*d->ticks;
    int meeting=peer_downbeat(peer,d->gridTick);
    int close=peer_downbeat(peer,end);
    int different=is_pattern(peer->activePlan) || is_pattern(d->activePlan) || n*d->ticks!=h->bar*h->ticks;
    int fixed=peer->v[6] || !peer->v[3] || peer->v[11];
    int backing=!fixed && d->trackMask==RouteB;
    // In a regular unison, make the larger cadence every eight bars;
    // in polymeter let the real intersection decide, including 7/8.
    int turn=(int)((d->localBars-1u)&7u);
    c.land=meeting && (different || !turn);
    int trade=backing!=((end/(32*DeckNormalTicks))&1);
    c.build=close && (different || turn==7) && (fixed || !trade);
    int busy=0;
    for(int j=0;j<n;j++)busy+=line[j].hit.power>.55f;
    c.space=(close && (different || turn==7) && !c.build) ||
            (busy*3>=2*n && (fixed || trade));
    // Only one partner yields the body of the kick. Preserve the
    // downbeat sample and leave the quieter high drums at full strength.
    const Clip*head=d->s+grid_index(d,grid,index);
    float low=head->timbre.low*head->timbre.confidence;
    PlayedStep other=line[0].hit;
    c.bass=(fixed || backing) && low>.44f && other.low>.44f && other.power>.30f;
    return c;
}

// Only score notes that the real renderer will schedule, using its own
// donor, density and continuity rules on local history. Loud matching
// timbres compete more than a high tap and a low drum. Keep the amount of
// activity close to the original proposal, even after a very busy call.
static unsigned respond(DSP*d,const DSP*peer,BarGrid grid,FormSpan span,int index,
                         unsigned stamp,unsigned avoid,int editable,unsigned*articulation){
    unsigned roles=*articulation;
    if(!editable || !peer || !plays_rhythm(d) || !plays_rhythm(peer) ||
       !peer->v[1] || !d->v[1] || !d->count || !d->nactive)return stamp;
    int n=grid.beats*grid.unit;
    if(n>grid.cycle-index)n=grid.cycle-index;
    Invitation line[BarSteps];
    int start=span.start+index;
    if(n<=0 || n>BarSteps)return stamp;
    // Mark only untouched regions. A single six-bit choice can extend
    // into the next bar, so it cannot be re-picked there after the fact.
    if(start && form_zone(start-1,span)==form_zone(start,span))
        editable&=~(1<<form_zone(start,span));
    uint64_t open=0;
    for(int i=0;i<n;i++)if(editable&(1<<form_zone(start+i,span)))open|=UINT64_C(1)<<i;
    if(!open)return stamp;
    int immediate=invitation(d,&peer->heard,line,n,grid.unit,open);
    if(!immediate)memset(line,0,sizeof(Invitation)*n);
    DuetCue cue=duet_cue(d,peer,grid,index,n,line);
    if(immediate && !jazz_style(d->v[15]) && n==span.length){
        unsigned shape=cue.build?DuetRise:cue.land?DuetSettle:cue.space?DuetSpace:DuetPlain;
        if(cue.bass)shape|=DuetBass;
        roles=(roles&4095u)|(shape<<12);
        *articulation=roles;
    }
    int quote=delayed_reply(d,&peer->heard,grid,span,roles,index,n,open,line);
    if(!immediate && !quote)return stamp;
    int previous=d->heard.prior;
    // Every zone has an independent six-bit choice in the existing seed.
    // A bar may touch several zones; never rewrite one already heard.
    for(int i=0;i<n;){
        int zone=form_zone(start+i,span);
        int end=i+1;
        while(end<n && form_zone(start+end,span)==zone)end++;
        int available=editable&(1<<zone);
        if(!(open>>i))break;
        // Let only the answering player press into a cadence. A crowded
        // phrase instead leaves room for the lead, especially after one.
        float pressure=0;
        int busy=0;
        for(int j=i;j<end;j++)busy+=line[j].hit.power>.54f;
        if(cue.space || busy*4>=3*(end-i))pressure=cue.depth;
        unsigned best=stamp,draw=mix(stamp+7919u*(unsigned)(start+i));
        float high=-1.e9f;
        int baseHits=0,bestPrior=previous;
        int choices=8+(d->v[3]+6)/13;
        for(int k=0;k<(available?choices:1);k++){
            unsigned cand=k?new_region(stamp,mix(draw+k*37u),zone):stamp;
            if(k && (cand==avoid || (zone==3 && (cand>>25)==(d->form.motif>>25) &&
                                                 d->form.answer)))continue;
            int prior=previous,wait=0,hits=0;
            float score=0;
            for(int j=i;j<end;j++){
                int at=index+j;
                unsigned seed=form_seed(cand,at,span);
                SlicePlan p=plan_slice(d,grid,at,seed,0,0,-1,cand,&prior,&wait,span,roles);
                if(!available || !p.play || !d->s[p.which].audible || !j)continue;
                float gain=p.shuffle?1.f-borrow_trim(d,grid,at,p.which):1.f;
                if(d->v[4]){
                    Touch touch=loop_touch(grid,at,span,cand,seed,d->stepFrames,
                                           .01*d->v[4],p.protect);
                    gain*=touch.gain;
                }
                gain*=p.shape;
                PlayedStep me=heard_step(d->s+p.which,gain);
                PlayedStep you=line[j].hit;
                float same=me.low*you.low+me.high*you.high;
                float importance=grid_start(grid,at)?.18f:at%grid.unit?1.f:.55f;
                float impact=.28f*p.shape+1.12f*me.power;
                impact*=stroke_presence(p);
                float collision=fmaxf(0.f,me.low*you.low-.18f);
                float space=pressure*(.32f+.38f*(p.twice!=0));
                float arc=cue.build?(.71f*j/n-.32f):cue.land?-.66f*(1.f-(float)j/n):0.f;
                float balance=cue.depth*(arc-2.25f*you.power*collision)-space;
                score+=importance*impact*(.62f+1.48f*line[j].reply+balance-
                                          you.power*(1.48f+.90f*same));
                hits++;
            }
            if(!k)baseHits=hits;
            int diff=abs(hits-baseHits);
            float cost=.23f*diff+.32f*diff*diff;
            score-=hits<baseHits?cost*(1.f-.5f*pressure):cost;
            if(!k)score+=.015f;
            if(score>high){high=score;best=cand;bestPrior=prior;}
        }
        previous=bestPrior;
        stamp=best;
        i=end;
    }
    return stamp;
}
