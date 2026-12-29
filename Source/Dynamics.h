#pragma once

// A fixed subdivision clock, different ways of playing inside a cell.
// Existing C edits use only the original, equal-spaced double.
enum { Tap=0, DoubleTap=1, SoftLead, DragLead, RisingThree, AnswerDouble };
static inline float depth_between(float x,float lo,float hi){
    return fmaxf(0.f,fminf(1.f,(x-lo)/(hi-lo)));
}

// Choose extra attacks only from the same local grouping. Contrast a
// round response with a bright one. Don't assign notes by instrument name
// and don't confuse a long, loud decay with a well-defined pickup.
static int local_donor(const DSP*d,BarGrid grid,int begin,int length,int which,
                       unsigned key,int needAttack,float color,float variety){
    int out=which;
    float best=-1.f;
    for(int j=-1;j<length && begin+j<grid.cycle;j++){
        int k=j<0?which:grid_index(d,grid,begin+j);
        const Clip*c=d->s+k;
        if(!c->audible || (j>=0 && k==which))continue;
        Timbre t=c->timbre;
        float clarity=.70f+.5f*t.focus-.40f*t.position;
        float timbre=(t.high+.45f*c->color-t.low)*t.confidence;
        float closeness=fminf(1.f,fabsf(timbre-color));
        float score=c->rms*clarity*(1.f-.54f*variety*closeness);
        if(needAttack){
            score*=1.f+.9f*t.focus;
            if(t.position>.47f)score*=.24f;
        }
        if(t.low>.7f && !j)score*=.70f;
        if(j<0)score*=1.22f-.74f*variety;
        else score*=(float)(.86+.28*rnd(key,210+j));
        if(score>best){best=score;out=k;}
    }
    return out;
}

// One gesture spans a beat, a group of eighths, or an entire turnaround.
// Everything comes from the immutable take, the played seed and the
// dials. A locked performance never needs the other track to replay.
static Inflection contour(const DSP*d,BarGrid grid,FormSpan span,int index,
                           unsigned stamp,unsigned role,unsigned gesture,int which,
                           int start,int stop,int pos,float fill,float x){
    Inflection v={.gain=1.f,.donor=which};
    int bar=grid.beats*grid.unit,offset=index%bar,length=stop-start;
    int distance=bar-offset,answer=role==VoiceAnswer,space=role==VoiceYield;
    int pickup=pos==length-1;
    unsigned motif=mix((stamp&127u)+13513u*(unsigned)((span.start+index-offset)/bar));
    // Give the middle of the dial a related question and answer. Begin
    // with a short shape, then displace it by one slot, or invert the
    // two levels. Extending to six slots preserves additive group heads.
    static const unsigned shape[]={5,10,9,6,12,13,11,14,3,7,5,9};
    static const unsigned hush[]={1,4,8,2,4,1,2,8};
    unsigned mask=space?hush[gesture%8]:shape[gesture%12];
    if(length==6)mask|=space?0:(gesture&16?32u:16u);
    if(length==2)mask=1u<<(gesture&1);
    int strong=(mask>>pos)&1;
    if(length==4 && !space && rnd(gesture,48)<depth_between(x,.14f,.54f)*.66f){
        unsigned call=shape[motif%12];
        int shift=((start/4)&1)?1+(int)((gesture>>7)&1u):0;
        strong=(call>>((pos+4-shift)%4))&1;
    }
    // The longer accent cycle is separate from the clock and the meter.
    // A group of three or five can walk over a four-note beat. A
    // supporting voice keeps one accent rather than doubling the lead.
    if(rnd(gesture,65)<depth_between(x,.34f,.86f)*.77f){
        int group=rnd(motif,61)<depth_between(x,.63f,1.f)?5:3;
        int at=(span.start+index+(int)(motif%group))%group;
        strong=at==0 || (answer && group==5 && at==3);
    }
    // Repeat a short pickup and its landing three times. The last
    // landing belongs to the NEXT downbeat; never schedule a second hit
    // there or force it into a silent opening. Leave mixed plans and
    // explicit additive accents in charge of their own cadences.
    int resolve=0;
    if(!space && grid.mask<=1 && bar>=10 && grid.cycle==span.length &&
       rnd(motif,94)<depth_between(x,.66f,1.f)*.78f){
        int step=3+(int)(motif&1u);
        int before=1+(int)((motif>>1)&1u);
        int next=(index+distance)%grid.cycle;
        if(distance<=2*step+before && d->s[grid_index(d,grid,next)].audible){
            resolve=distance%step==0?2:distance%step==before?1:0;
            strong=resolve!=0;
        }
    }

    // Even depth 1 makes a small audible contrast in the selected group.
    // Preserve a moving floor under the lead, instead of gating notes.
    float depth=.23f+.77f*(x*(1.75f-.75f*x));
    float dip=(space?.87f:answer?.80f:.74f);
    dip*=.58f+.42f*fill;
    if(!pos)dip*=.78f;
    float shade=(float)rnd(gesture,81+pos);
    float accent=(space?.03f:.12f)+.055f*shade;
    v.gain=strong?1.f+depth*accent:1.f-depth*dip*(.94f+.10f*shade);
    if(resolve==1)v.gain*=.68f+.18f*(1.f-distance/(float)bar);
    if(!strong){
        // A bass player leaves space with the end of a note as well as
        // its start. Only shorten its sustain, never cut off the attack.
        v.damp=depth_between(x,.06f,.86f)*(space?.82f:.58f)*(.70f+.30f*shade);
        return v;
    }
    if(space || !pos)return v;
    float fillBias=depth_between(x,.28f,1.f);
    int canPlay=answer && pickup && (bar-stop)%8==0 && fill>.24f;
    int flourish=canPlay && rnd(gesture,71)<fillBias*(1.35f-.39f*fillBias);
    // On a cadential pickup preferentially borrow a local attack.
    // Alternate low and bright strokes without tuning the recording.
    float variety=depth_between(x,.12f,.99f);
    if(flourish || rnd(gesture,43+pos)<depth_between(x,.08f,.87f)){
        float color=((pos+(gesture>>6))&1u)?.78f:-.46f;
        if(resolve)color=resolve==1?.74f:-.42f;
        v.donor=local_donor(d,grid,index-pos,length,which,gesture,flourish,color,variety);
    }
    const Clip*c=d->s+v.donor;
    if(flourish && c->audible && c->timbre.position<.49f){
        // Slowly open up the choice of embellishment. Short pickups
        // stay playable at high tempos, with no pre-roll or latency.
        float u=(float)rnd(gesture,130);
        if(u<depth_between(x,.82f,1.f)*.42f)v.roll=RisingThree;
        else if(u>.995f-depth_between(x,.63f,.99f)*.28f && x>.63f)v.roll=DragLead;
        else if(u<.29f)v.roll=SoftLead;
        else if(rnd(gesture,131)<depth_between(x,.40f,.82f)*.68f)v.roll=AnswerDouble;
        else v.roll=DoubleTap;
    }
    return v;
}

// Keep attacks tied to the sixteenth, and restart the same stereo source
// reader at each stroke. Grace notes borrow time only from this pickup.
// The main downbeat remains untouched. The edges taper on both channels.
static inline void play_ornament(int kind,int span,int*age,float*scale){
    int t=*age,part=span;
    float gain=1;
    if(kind==SoftLead || kind==DragLead){
        int n=kind==DragLead?2:1;
        int grace=kind==DragLead?696:912;
        if(grace>span/(n+2))grace=span/(n+2);
        if(grace<1){*scale=0;return;}
        if(t<n*grace){
            gain=t>=grace?.57f:kind==DragLead?.32f:.43f;
            part=grace;t%=grace;
        }else{part=span-n*grace;t-=n*grace;}
    }else if(kind==RisingThree){
        int one=span/3,two=2*span/3;
        if(t<one){part=one;gain=.44f;}
        else if(t<two){part=two-one;t-=one;gain=.72f;}
        else{part=span-two;t-=two;}
    }else{
        int half=(span+1)/2;
        if(t>=half){t-=half;part=span-half;gain=kind==AnswerDouble?1.f:.73f;}
        else{part=half;gain=kind==AnswerDouble?.56f:1.f;}
    }
    *age=t;
    *scale*=gain;
    *scale*=fminf(1.f,fminf(t/30.f,(part-t)/75.f));
}
