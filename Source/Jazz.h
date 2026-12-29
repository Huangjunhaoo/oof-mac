#pragma once

// A three-eighth group has six cells and its last eighth is cell 4.
// Starting a new four-cell gesture halfway through it used to turn the
// first response in the next group into a quarter note.
typedef struct {int part,width;} JazzPulse;
static inline JazzPulse jazz_pulse(BarGrid g,int at){
    int first=0,end=g.beats*g.unit;
    if(g.unit==2){
        if(g.mask>1){
            int i=at/2;
            while(i && !(g.mask&(1u<<i)))--i;
            first=2*i;
            for(++i;i<g.beats;i++)if(g.mask&(1u<<i)){end=2*i;break;}
        }else if(!(g.beats%3)){
            first=at-at%6;end=first+6;
        }
        // In an unmarked odd run keep the last three eighths together.
        while(end-first>6 && at-first>=4)first+=4;
    }
    if(end-first>6 || g.unit!=2)return (JazzPulse){(at-first)%4,4};
    return (JazzPulse){at-first,end-first};
}

// Rank only existing attacks in a single pulse. A quiet decay, missing
// subdivision or an attack beyond a truncated take cannot win a reply.
static inline int jazz_target(const DSP*d,BarGrid g,int start,int width,int prefer,int airy){
    int chosen=-1;
    float best=0;
    for(int j=1;j<width && start+j<g.cycle;j++){
        const Clip*c=d->s+grid_index(d,g,start+j);
        Timbre t=c->timbre;
        if(!c->audible || c->rise<0 || t.focus<.08f || c->map.n>1)continue;
        float tone=airy?(1.f-t.low*t.confidence)*(.38f+.62f*t.high*t.confidence):1.f;
        float score=tone*(.45f+.55f*t.focus)*(.55f+.45f*c->weight);
        score*=j==prefer?1.56f:1.f-.08f*abs(j-prefer);
        if(score>best){best=score;chosen=j;}
    }
    return chosen;
}

// The same pace is available to the live player, accent preview and
// dialogue planner. At fast tempi give priority to the original stroke.
static inline float jazz_fast(const DSP*d){
    float tempo=d->v[0];
    if(d->ticks>0 && d->ticks!=DeckNormalTicks)tempo*=(float)DeckNormalTicks/d->ticks;
    return depth_between(tempo,1260.f,2220.f);
}

// A foreground tap must exist in its own right. The transfer into a
// silent final beat can happen on the preceding pulse, never a new note.
static inline int jazz_cue(const DSP*d,BarGrid g,int start,int width,int remaining){
    if(remaining<0 || remaining>6 || start+width+remaining>g.cycle)return -1;
    if(remaining){
        JazzPulse last=jazz_pulse(g,g.beats*g.unit-1);
        if(remaining!=last.width || jazz_target(d,g,start+width,remaining,remaining-1,0)>=0)
            return -1;
        const Clip*c=d->s+grid_index(d,g,start+width);
        if(c->audible && c->rise>=0)return -1;
    }
    return jazz_target(d,g,start,width,width-1,0);
}

#include "Spiritual.h"

// Jazz profiles are playing instructions, not recordings or MIDI patterns.
// Move only an existing eighth offbeat's attack. A recorded late attack
// uses up the target delay. At a fast tempo straighten out towards even
// eighths. Never add another delay on top of the player's humanization.
static inline int jazz_late(const Clip*c, BarGrid g,int index,int slot,double step,int depth){
    if(spiritual_style(slot))return slot==JazzJohn?triplet_delay(c,g,index,step,depth):0;
    if(!jazz_style(slot) || !c->audible || g.unit==2 || index%4!=2 ||
       grid_start(g,index) || c->rise<0 || step<=0 || c->map.n>1)return 0;
    if(slot==JazzBrush && c->timbre.focus<.18f)return 0;
    double bpm=720000./step;
    double space=depth_between((float)bpm,78.f,236.f);
    double pull=slot==JazzBrush?.125:slot==JazzBop?.31:.365;
    double fraction=pull*(1.-.96*space)*(.72+.0028*depth);
    double target=fmin(1584.,step*fraction);
    // A light pickup after 1 or 3 sits a little closer to straight
    // time than the characteristic skip after 2 or 4. In 3/4 and odd
    // lengths count from the bar line, not the start of a long take.
    int at=index%(g.beats*g.unit);
    if(slot==JazzSwing && !(at/4%2))target*=1.-.12*depth_between((float)depth,0.f,100.f);
    double residual=target-step*c->rise;
    return residual>=48?(int)residual:0;
}

// A's time and B's responses are complementary, but neither is a
// fixed instrument. Use only evidence in the current track. The dialogue
// planner evaluates these exact same accents against completed peer beats.
static Inflection jazz_phrase(const DSP*d,BarGrid g,FormSpan span,int index,
                            unsigned stamp,unsigned roles,int which,float fill,int slot){
    if(spiritual_style(slot))return spiritual_line(d,g,span,index,stamp,roles,which,fill,slot);
    Inflection note={.gain=1,.donor=which};
    int bar=g.unit*g.beats,at=index%bar;
    if(!at || grid_start(g,index) || !d->s[which].audible)return note;
    JazzPulse pulse=jazz_pulse(g,at);
    int part=pulse.part,beat=at/4;
    int eighth=part && !(part&1),quarter=part==0;
    int backbeat=(beat&1) && g.unit==4;
    int depth=d->v[3];
    float x=depth_between((float)depth,0,100);
    unsigned zone=form_zone(span.start+index-part,span);
    unsigned role=depth?phrase_role(roles,span,index):VoicePlain;
    unsigned gesture=mix((stamp&127u)+((stamp>>(6*zone))&0x1f80u)
                         +97871u*(unsigned)(span.start+index-part));
    int answer=role==VoiceAnswer,comp=role==VoiceYield;
    int side=d->trackMask==RouteB;
    int trading=slot==JazzTrade && depth>0;
    unsigned measure=((roles>>12)+span.measure+index/bar)&7u;
    if(trading){
        answer=(measure>=4u)==side;
        comp=!answer;
    }
    const Clip*c=d->s+which;
    Timbre t=c->timbre;
    // Respect an unbroken sweep. A transient tap can speak louder,
    // while the side of the brush carries the pulse through the stroke.
    if(slot==JazzBrush){
        float tap=depth_between(t.focus,.085f,.43f);
        if(!tap)return note;
        if(c->map.n && t.focus>.18f)tap=fmaxf(tap,.55f);
        float swell=.5f-.5f*cosf(6.2831853f*at/bar);
        // Opposed half-bar sweeps support one another. Keep the
        // broad bed nearly flat and phrase only the audible taps.
        float arc=side?1.f-swell:swell;
        float bed=.97f+.055f*swell;
        float turn=(at==bar-1 && part!=pulse.width-2)?.70f:1.f;
        int reply=(part==pulse.width-2 || at==bar-1) && !comp &&
                  rnd(gesture,133)<turn*(.12f+x*(answer?.80f:.54f));
        float attack=quarter?(backbeat?1.09f:1.015f):reply?1.f+.19f*x:
                       .77f-x*(comp?.47f:.32f);
        float contour=1.f-x*(.16f*(1.f-arc)+(reply?0.f:.06f*jazz_fast(d)));
        note.gain=bed+tap*(attack*contour-bed);
        note.damp=tap*tap*(reply?.01f:.045f)*x;
        return note;
    }
    int lead=trading && answer;
    int bop=slot==JazzBop || lead;
    int left=bar-at+part-pulse.width;
    int handoff=trading && (measure&3u)==3u && !left;
    float intensity=.18f+.82f*x;
    // A low, quiet pulse under a foreground player. Keep 2 and 4
    // legible, including during the most active solo.
    if(quarter){
        float accent=backbeat?.12f:.036f;
        note.gain=1.f+accent*(.55f+.45f*x);
        if(comp)note.gain*=1.f-x*(trading?.54f:.17f);
        if(lead)note.gain*=1.f+.08f*x;
        return note;
    }
    // Skip strokes after 2 and 4. An answering player can also phrase
    // across groups of three beats or interrupt a rest with a short hit.
    int skip=eighth && (backbeat || (pulse.width==6 && part==4));
    int crossed=(span.start+index-part)/4%3==(int)((stamp&127u)%3);
    int pickup=at==bar-1;
    float availability=answer?.90f:slot==JazzSwing?.30f:.53f;
    int call=!comp && rnd(gesture,12)<x*(availability+(bop?.22f:0));
    int target=bop && (crossed || rnd(gesture,101)<.46f)?pulse.width-1:pulse.width-2;
    // A short three-pulse cell: state the offbeat, lean on the
    // following pickup, then let the reply come in early. Its opening
    // stays linked to the motif, while a returning soloist can invert it.
    if(bop && pulse.width>=4 && rnd(gesture,104)<x*(answer?.80f:.56f)){
        // Count grouped eighths as gestures (e.g. 3+2+2), not
        // arbitrary fours that restart in the middle of a group.
        unsigned step=(unsigned)(at-part)/4;
        if(g.unit==2 && g.mask>1){
            int beatStart=(at-part)/2;
            step=__builtin_popcount((unsigned)g.mask&((1u<<beatStart)-1u));
        }
        unsigned offset=((stamp&127u)+(lead?measure&1u:0u))%3u;
        unsigned figure=(step+offset)%3u;
        target=figure==0?pulse.width-2:figure==1?pulse.width-1:1;
        if(lead && (measure&3u)==2u)target=pulse.width-target;
    }else if(bop && !crossed && rnd(gesture,104)<.18f)target=1;
    if(bop && call){
        int hit=jazz_target(d,g,index-part,pulse.width,target,0);
        // A missing accent can become a syncopation, or remain a rest.
        // Do not promote the same lone tap on every sparse beat.
        target=hit==target || rnd(gesture,116)<.48f+.12f*answer ? hit:-1;
    }
    int punch=call && part==target;
    // On the fourth bar let the next soloist pick up the last existing
    // attack. The outgoing soloist leaves its tail and stops ornamenting.
    if(trading && (measure&3u)==3u && x>.37f){
        int cue=jazz_cue(d,g,index-part,pulse.width,left);
        if(part==cue){
            note.gain=lead?1.f-.58f*x:.80f+.27f*x;
            return note;
        }
    }
    int accent=punch || (skip && !comp);
    if(accent){
        note.gain=1.f+intensity*(punch?(bop?.31f:.15f):.10f);
        if(punch && bop)note.damp=.20f*x;
    }else{
        float dip=comp?.82f:eighth?.36f:bop?.57f:.68f;
        note.gain=1.f-(.36f+.64f*x)*dip*(.70f+.30f*fill);
        note.damp=(comp?.42f:.23f)*intensity;
    }
    if(trading){
        if(comp)note.gain*=1.f-.44f*x;
        else{
            // The first solo bar leaves room. The next two build,
            // then the outgoing voice recedes into the handoff.
            static const float phrase[4]={-.04f,.045f,.11f,-.04f};
            float cadence=(measure&3u)==3u?.24f*(float)at/bar:0;
            note.gain*=1.f+x*(phrase[measure&3u]-cadence);
        }
    }else if(slot==JazzSwing){
        // Keep a clear pair on two and four even when the lead is busy.
        if(skip && !comp)note.gain*=1.f+x*(at-part+pulse.width==bar?.035f:.085f);
        else if(eighth && !punch)note.gain*=1.f-.10f*x;
        if(!eighth && !punch)note.gain*=1.f-.16f*x*jazz_fast(d);
    }
    // When the local material permits, set a dark counter-accent
    // against the brighter timekeeper. Never borrow across a bar line,
    // an additive group boundary, or an explicitly removed hit.
    // Preserve a played skip note that already sits behind the beat.
    int behind=eighth && c->rise>.065f;
    if(punch && !behind && g.mask<=1 && g.unit!=2 && x>.24f && rnd(gesture,14)<x){
        int length=bar-at+part;
        if(length>4)length=4;
        float color=(bop && !skip && rnd(gesture,82)<.70f)?-.66f:.83f;
        note.donor=local_donor(d,g,index-part,length,which,gesture,1,color,x);
    }
    // Punctuation, not a roll on every beat. Leave the supporting
    // voice alone during a handoff. Keep both attacks inside the cell.
    if(bop && !comp && !handoff && fill>.24f && x>.40f && (pickup || (punch && part==3 && backbeat)) &&
       !d->s[note.donor].map.n && d->s[note.donor].rise>=0 &&
       d->s[note.donor].timbre.position<.40f &&
       rnd(gesture,90)<(x-.40f)*(lead && pickup?1.6f:.94f)*(1.f-.66f*jazz_fast(d))){
        note.roll=x>.78f && pickup && jazz_fast(d)<.45f?RisingThree:rnd(gesture,87)<.46f?SoftLead:AnswerDouble;
        note.damp=0;
    }
    return note;
}

// A ringing cymbal, bass sustain or already articulated roll must not
// become another pickup. Limit articulation to the actual front of the
// stroke. This is also used by the preview, so cues match what is heard.
static Inflection jazz_line(const DSP*d,BarGrid g,FormSpan span,int index,
                            unsigned stamp,unsigned roles,int which,float fill,int slot){
    const Clip*c=d->s+which;
    Timbre t=c->timbre;
    if(t.focus<.045f && !c->map.n)return (Inflection){.gain=1.f,.donor=which};
    Inflection v=jazz_phrase(d,g,span,index,stamp,roles,which,fill,slot);
    float clarity=depth_between(t.focus,.045f,.42f);
    if(c->map.n>1 || c->rise<0)clarity*=.36f;
    if(clarity<1.f){
        v.gain=1.f+clarity*(v.gain-1.f);
        v.damp*=clarity;
    }
    if(clarity<.58f || t.low*t.confidence>.72f){
        v.donor=which;v.roll=0;v.damp=0;
    }
    if(v.donor!=which){
        const Clip*other=d->s+v.donor;
        if(other->rise<0 || other->map.n>1 || other->rms>1.7f*c->rms){
            v.donor=which;v.roll=0;
        }
    }
    return v;
}
