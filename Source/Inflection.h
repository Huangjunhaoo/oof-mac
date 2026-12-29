#pragma once

// A pattern of accents, independent of the density lottery. Select a
// physical beat or the two/three eighths of an additive meter as one
// gesture. Its subdivisions share a contour, not unrelated gain draws.
typedef struct {float gain;int donor,roll;float damp;} Inflection;
#include "Dynamics.h"
static Inflection inflect(const DSP*d,BarGrid grid,FormSpan span,int index,
                          unsigned stamp,unsigned roles,int which,double fill){
    Inflection result={.gain=1.f,.donor=which};
    unsigned role=phrase_role(roles,span,index);
    int amount=d->v[3];
    if(!role || !amount || !d->nactive || grid_start(grid,index))return result;
    int bar=grid.beats*grid.unit,offset=index%bar;
    if(!offset)return result;
    int start=offset-offset%4,stop=start+4;
    if(grid.mask>1){
        int group=offset/grid.unit;
        while(group>0 && !(grid.mask&(1u<<group)))--group;
        int limit=group+1;
        while(limit<grid.beats && !(grid.mask&(1u<<limit)))++limit;
        int first=group*grid.unit;
        start=first+(offset-first)/4*4;
        stop=limit*grid.unit;
        // Include the last pair of a group of three eighths as a pickup.
        if(stop-first==6)start=first;
        else if(stop>start+4)stop=start+4;
    }
    if(stop>bar)stop=bar;
    int length=stop-start,pos=offset-start;
    if(length<=1)return result;
    int zone=form_zone(span.start+index,span);
    unsigned local=((stamp>>(6*zone))&0x1f80u)|(stamp&127u);
    unsigned gesture=mix(local+97871u*(unsigned)(span.start+index-pos));
    if(roles&(1u<<(8+zone)))
        return contour(d,grid,span,index,stamp,role,gesture,which,start,stop,pos,(float)fill,
                       fminf(1.f,amount*.01f));
    // Unmodified 0.4.60 turns use the original two-level contour below.
    // 1 = group head, 2 = e, 4 = &, 8 = a. A pair can answer on
    // the upbeat or anticipate the next group. For 3/8 use six slots.
    static const unsigned lead[]={5,10,9,6,12,13,11,14};
    static const unsigned space[]={1,4,1,8,4,2,1,4};
    unsigned draw=gesture&7;
    unsigned accents=role==VoiceYield?space[draw]:lead[draw];
    if(length==6)accents|=role==VoiceYield?0:(gesture&16?32u:16u);
    if(length==2)accents=1u<<(gesture&1);
    int strong=(accents>>pos)&1;
    float x=fminf(1.f,amount*.01f);
    float depth=x*(1.90f-.90f*x);
    const Clip*chosen=d->s+which;
    // Retain the impact of the group's head and don't thin sparse takes
    // twice. In dense loops the supporting player can fall to ghost level.
    float dip=role==VoiceYield?.84f:role==VoiceAnswer?.78f:.67f;
    if(!pos)dip*=.78f;
    dip*=.56f+.44f*(float)fill;
    result.gain=strong ? 1.f+depth*(role==VoiceYield?.025f:.13f):1.f-depth*dip;
    if(role==VoiceYield || !strong)return result;

    // At higher settings, answer with an actual local stroke instead of
    // accenting a tail. Repeat a hit in the same group, without reversing,
    // transposing or taking a sample from the other player. Never add
    // an event in a cell that the density dial already omitted.
    int pickup=pos==length-1;
    float chance=fminf(1.f,fmaxf(0.f,(x-.25f)*1.45f));
    if(pos && rnd(gesture,43+pos)<chance){
        float best=chosen->audible?chosen->rms*(.92f+.35f*chosen->timbre.focus):0;
        if(role==VoiceAnswer && pickup)best*=.58f;
        int begin=index-pos;
        for(int j=0;j<length && begin+j<grid.cycle;j++){
            int source=grid_index(d,grid,begin+j);
            const Clip*c=d->s+source;
            if(source==which || !c->audible)continue;
            float front=1.f-.46f*c->timbre.position;
            float quality=c->rms*(.74f+.60f*c->timbre.focus)*front;
            if(!j && c->timbre.low>.72f)quality*=.74f;
            if(quality>best){result.donor=source;best=quality;}
        }
    }
    // A measured double on the way INTO a beat. At most one in a pair
    // of beats; only use an attack that will fit the first half-cell.
    const Clip*c=d->s+result.donor;
    if(role==VoiceAnswer && pickup && x>.55f && fill>.24 && c->audible &&
       c->timbre.position<.43f && (bar-stop)%8==0 &&
       rnd(gesture,71)<(x-.55f)*1.62f)
        result.roll=1;
    return result;
}
