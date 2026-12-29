#pragma once

// Keep the three-way pulse on the common clock. The second and third
// sixteenths can move towards 1/3 and 2/3 of the beat. Deduct any delay
// already in the recording. A continuous wash or an additive group keeps
// its original timing, as does the first attack in every measure.
static inline double triplet_offset(const Clip*c,BarGrid g,int index,int depth){
    int part=index%4;
    if(!c->audible || c->rise<0 || g.unit==2 || g.mask>1 || grid_start(g,index) ||
       !part || part==3 || c->timbre.focus<.12f || c->map.n>1)return 0;
    double pull=.46+.54*depth_between((float)depth,0,100);
    return part*(pull/3.)-c->rise;
}
static inline int triplet_delay(const Clip*c,BarGrid g,int index,double step,int depth){
    double residual=step>0 ? step*triplet_offset(c,g,index,depth):0;
    return residual>=48?(int)residual:0;
}

// Use the actual slice colours and attack envelopes as evidence, never
// assign an instrument to a lane. All decisions depend only on the
// stored performance, material, controls and metrical position. The
// dialogue search, cursor, live renderer and Q replay hear the same part.
static Inflection spiritual_line(const DSP*d,BarGrid g,FormSpan span,int index,
                                 unsigned stamp,unsigned roles,int which,float fill,int slot){
    Inflection v={.gain=1.f,.donor=which};
    const Clip*c=d->s+which;
    int bar=g.beats*g.unit,at=index%bar;
    if(!at || grid_start(g,index) || !c->audible)return v;
    JazzPulse pulse=jazz_pulse(g,at);
    int part=pulse.part;
    float x=depth_between((float)d->v[3],0,100);
    unsigned role=x?phrase_role(roles,span,index):VoicePlain;
    unsigned phase=x?roles>>12:0;
    unsigned measure=(phase+span.measure+index/bar)&7u;
    int side=d->trackMask==RouteB;
    int lead=role==VoiceAnswer,space=role==VoiceYield;
    unsigned zone=form_zone(span.start+index-part,span);
    unsigned local=(stamp&127u)|((stamp>>(6*zone))&0x1f80u);
    unsigned key=mix(local+97871u*(unsigned)(span.start+index-part));
    Timbre t=c->timbre;
    float bass=depth_between(t.low*t.confidence,.26f,.80f);
    float air=depth_between(t.high*t.confidence,.12f,.69f);
    float tap=depth_between(t.focus,.045f,.46f);
    float detail=.62f+.38f*fill;
    float fast=jazz_fast(d);
    int pickup=at==bar-1;
    if(slot==JazzSanders){
        // Over eight real bars: establish a low pulse, progressively
        // bring in answering hands, crest on seven and exhale on eight.
        static const float arc[8]={0,.12f,.24f,.44f,.61f,.79f,1,.26f};
        float build=x*arc[measure];
        int front=(at*2<bar)!=side;
        int call=!space && (lead || front || (x>.25f && (measure&1u)));
        int accent=part==pulse.width-1-(int)(key&1u);
        // The crest changes the spacing before it changes the volume.
        // Fast pulses favour a single answering hand over a spray of taps.
        float extra=build*(.65f-.27f*fast);
        int reply=call && (accent || (part && rnd(key,44+part)<extra));
        float level=part?(.43f+.30f*build):(.93f+.11f*build);
        if(reply)level=.94f+.32f*build+.10f*x*lead;
        // Leave room for the crest even when the seventh bar happens
        // to be the backing voice. Release the upper taps on bar eight.
        if(part && measure==6u)level*=1.f+.13f*x;
        if(part && measure==7u)level*=1.f-.47f*x*at/bar;
        if(part && measure<6u){
            // Draw a two-bar breath in the upper part. Exchange its
            // leading half between lanes without moving the low pulse.
            int outside=front==(int)(measure&1u);
            if(outside)level*=1.f-.18f*x*(1.f-.5f*build);
        }
        if(space && part)level*=.48f+.24f*build;
        float foundation=part?.90f:1.045f;
        v.gain=1.f+detail*((level-1.f)*(1.f-bass)*tap+(foundation-1.f)*bass);
        // A neighbouring answering drum may colour an accented tap.
        // Stay within this beat and never borrow across an additive head.
        if(reply && tap>.5f && bass<.32f && g.mask<=1 && g.unit!=2 &&
           rnd(key,61+part)<.65f*build){
            int length=bar-at+part;if(length>4)length=4;
            v.donor=local_donor(d,g,index-part,length,which,key,1,side?.75f:-.35f,x);
        }
        if(reply && build>.54f && pickup && fill>.32f && bass<.32f && tap>.5f &&
           !d->s[v.donor].map.n &&
           d->s[v.donor].timbre.position<.37f && rnd(key,72)<build*(.86f-.4f*fast))v.roll=AnswerDouble;
        return v;
    }
    if(slot==JazzJohn){
        // The saved phase represents the start of this cycle in eighths.
        // A three-beat wave crosses the downbeat, including through 4+5
        // and unlike meters. The second player swells as the first ebbs.
        int clock=(int)((2*phase+(unsigned)(span.start+index))%12u);
        float wave=1.f-fabsf(clock-6.f)/6.f;
        if(side)wave=1.f-wave;
        int cross=(clock+side)%3==0;
        int answer=!space && part==(1+(int)(key&1u));
        float crest=.36f+x*(wave-.12f);
        int last=part==pulse.width-1;
        float flow=last?.22f:part?.72f:.97f;
        // A grouped bar already supplies its own time grid. Carry the
        // same three-beat wave through it with accents alone.
        int grouped=g.unit==2 || g.mask>1;
        if(cross)flow+=.24f+.15f*x;
        if(grouped && part && !cross && !last)flow*=1.f-.19f*x;
        if(answer)flow+=.19f+.15f*x;
        if(space)flow*=part?.44f:.86f;
        else if(lead && part)flow*=1.11f;
        float force=flow*(.62f+.54f*crest);
        force=fminf(1.46f,force);
        v.gain=1.f+detail*(force-1.f)*(.85f+.15f*tap);
        // Do not squeeze a roll into a delayed subdivision. Use only
        // an existing early pickup, and leave sustained cymbals alone.
        if(!space && last && (cross || pickup) && wave>.48f && fill>.30f &&
           x>.45f && tap>.60f && t.position<.33f && !c->map.n && rnd(key,31)<x*(.79f-.33f*fast)){
            v.roll=x>.78f && cross && fast<.40f?RisingThree:SoftLead;
            v.gain=.88f+.23f*wave;
        }
        // After a late triplet, soften the fourth sixteenth so a fast
        // pair does not obscure the three-part pulse. Leave an isolated
        // pickup alone. Retain the three-beat wave on the common clock.
        if(last && g.unit!=2 && g.mask<=1 && x>.25f){
            const Clip*prev=d->s+grid_index(d,g,index-1);
            if(triplet_offset(prev,g,index-1,d->v[3])>.40){
                v.gain*=1.f-(v.roll?.27f:.50f)*x;
                // The fourth sixteenth may now be only 21 ms beyond
                // the triplet. Reserve grace notes for the final pickup.
                if(fast>.60f && !pickup){
                    v.roll=0;
                    v.gain*=1.f-.20f*fast*x;
                }
                if(v.roll==RisingThree)v.roll=SoftLead;
            }
        }
        return v;
    }
    // Let sustained low voices and brush/cymbal tails ring. Pick out a
    // single upper tap from a beat, leave the rest at ghost level, and
    // use no shortened notes, extra retriggers or timing displacement.
    float bed=1.f+.035f*x*(1.f-fabsf((float)measure-3.5f)/3.5f);
    // On alternating bars, the two lanes lean towards opposite halves.
    // Preserve single taps and keep the other hand below the long wash.
    int opening=(at*2<bar)!=(side^(int)(measure&1u));
    float room=1.f-x*(opening?.07f:.26f)*(.65f+.35f*fast);
    int target=1+(int)(key%(pulse.width-1));
    int bloom=!space && part && part==jazz_target(d,g,index-part,pulse.width,target,1) &&
              (part==target || rnd(key,89)<.38f+.12f*lead) &&
              rnd(key,88)<(.29f+.37f*air+.25f*lead)*room;
    float lift=bloom?1.f+.25f*x*air+.11f*lead:
               (!part?.60f:.34f)-x*(space?.22f:.14f);
    if(part && !bloom)lift*=room;
    float move=tap*(1.f-bass)*detail;
    v.gain=bed+move*(lift-bed);
    return v;
}
