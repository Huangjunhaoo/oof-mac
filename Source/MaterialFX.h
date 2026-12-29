#pragma once
// The scheduler chooses one gesture for an actual onset. All reads use the
// pinned, immutable 48 kHz clip. No rescanning the palette or queuing events.
enum { FxLift,FxReverse,FxRoll,FxBrake,FxRatchet,FxGrain,FxCatch,FxStair,FxHalf,FxGlide,FxCount };
static double rnd(uint32_t,int);

// Integrate a linear speed ramp across the available part of the source.
// Any time left over in this subdivision is silence, never a held sample.
static inline DubPiece material_fx_piece(int length,int start,int limit,float from,float to){
    int span=1+(int)((length-1)*2.f/(from+to));
    if(span>limit)span=limit;
    return (DubPiece){start,span,from,.5f*(to-from)/fmaxf(1,span-1),1};
}
static inline void material_fx_begin(DubReader*r,int percent,unsigned seed,float step,int mode,int copies){
    int length=r->slot->clip->length;
    if(percent<=0 || (unsigned)mode>=FxCount || length<16)return;
    // Long notes take their gesture over the held interval. A sixteenth
    // would truncate a vowel even when the rhythm has space for it.
    int ceiling=r->slot->role==MaterialLong?MaterialSeconds*SR:18000;
    int beat=(int)roundf(fminf(ceiling,fmaxf(2400,step)));
    float x=.01f*(percent>100?100:percent);
    r->fxMode=mode;r->fxCount=1;
    if(mode==FxGrain){
        // Two complementary windows. Begin with the real attack, then
        // slow the *scan* to a near standstill without detuning the grains.
        int hop=(int)roundf(fminf(length*.25f,fminf(beat*.22f,1488.f-1104.f*x)));
        r->grain.seed=seed;r->grain.hop=hop;
        r->grain.span=r->remaining=beat;
        r->grain.scan=.52f*(1-x)+.015f;
        r->grain.pan=(rnd(seed,188)<.5f?-1.f:1.f)*(.10f+.46f*x);
        r->grain.prior=r->grain.current=0;
        return;
    }
    if(mode==FxCatch){
        // Emit the attack first. Rewind the exact samples just emitted,
        // turning around on one sample with no jump and no second voice.
        int turn=(int)roundf(beat*(.28f+.21f*x));
        if(turn>length)turn=length;
        r->piece[0]=(DubPiece){0,2*turn-1,1,0,1};
        r->remaining=2*turn-1;
        return;
    }
    if(mode==FxRoll || mode==FxRatchet || mode==FxStair){
        int minimum=mode==FxRoll?2:3;
        int count=copies<minimum?minimum:copies>DubPieces?DubPieces:copies;
        r->fxCount=count;
        float bend=mode==FxRatchet?.30f+.50f*x:0;
        int up=rnd(seed,180)<.5f;
        int start=0;
        for(int i=0;i<count;i++){
            float u=(i+1.f)/count;
            // A concave time map closes up the gaps yet lands exactly on
            // the next sixteenth, including at fractional subdivisions.
            int end=(int)roundf(beat*u*(1+bend*(1-u)));
            float phase=(float)i/(count-1);
            float rate=1.f;
            if(mode==FxStair){
                float semitones=roundf(phase*(x>.70f?12:x>.35f?7:5));
                rate=exp2f((up?1.f:-1.f)*semitones/12.f);
            }else if(mode==FxRatchet)rate+=x*x*phase*.82f;
            else if(x>.70f && rnd(seed,181)<.4f && (i&1))r->fxReverse|=1<<i;
            r->piece[i]=material_fx_piece(length,start,end-start,rate,rate);
            r->piece[i].gain=1.f/(1.f+.13f*i);
            start=end;
        }
        DubPiece last=r->piece[count-1];
        r->remaining=last.start+last.length;
        return;
    }
    float from=1,to=1;
    int limit=length*2;
    if(mode==FxReverse){
        limit=beat;r->fxReverse=1;
    }else if(mode==FxLift){
        float lift=x*(.10f+x*(.55f+.65f*(float)rnd(seed,176)));
        from+=.38f*lift;to+=1.50f*lift;
    }else if(mode==FxBrake){
        // Finish just above standstill and fade before reaching DC.
        to=1-.97f*x;limit=beat;
    }else if(mode==FxHalf)from=to=1-.5f*x;
    else if(mode==FxGlide)to=rnd(seed,182)<.5?1+x:1-.5f*x;
    r->piece[0]=material_fx_piece(length,0,limit,from,to);
    r->remaining=r->piece[0].length;
}

// Five-tap binomial low-pass at high playback speeds. All interpolation
// weights are nonnegative and sum to one. The attack and tail are bounded.
static inline float material_fx_read(const LiveSlot*c,float at,float speed){
    int i=(int)at;
    if(i>=c->length-1)return c->data[c->length-1];
    const float*p=c->data+i;
    float k=at-i;
    float y=p[0]+k*(p[1]-p[0]);
    if(speed<=1 || i<2 || i+3>=c->length)return y;
    float a=p[-2]+4*p[-1]+6*p[0]+4*p[1]+p[2];
    float b=p[-1]+4*p[0]+6*p[1]+4*p[2]+p[3];
    return y+fminf(1,speed-1)*((a+k*(b-a))*(1.f/16)-y);
}
static inline float material_fx_fade(float x){
    return x>=1.f?1.f:x*x*(3.f-2.f*x);
}
static inline float material_fx_grain(DubReader*r,const LiveSlot*c,int pos,float*side){
    int hop=r->grain.hop,t=pos%hop;
    if(!t && pos){
        r->grain.prior=r->grain.current;
        float jitter=((float)rnd(r->grain.seed,190+pos/hop)-.5f)*.58f*hop;
        int start=(int)fmaxf(0,pos*r->grain.scan+jitter);
        r->grain.current=start>c->length-2*hop?c->length-2*hop:start;
        r->grain.pan=-r->grain.pan;
    }
    float w=pos<hop?1.f:material_fx_fade((float)t/hop);
    float a=(1-w)*c->data[r->grain.prior+hop+t];
    float b=w*c->data[r->grain.current+t];
    float fade=material_fx_fade(fminf(pos*(1.f/36),(r->grain.span-1-pos)*(1.f/124)));
    float gain=fade/(1+fabsf(r->grain.pan));
    *side=(b-a)*r->grain.pan*gain;
    return (a+b)*gain;
}
static inline float material_fx_sample(DubReader*r,float*side){
    const LiveSlot*c=r->slot->clip;
    int pos=r->pos++;
    if(!r->fxCount)return c->data[pos];
    if(r->fxMode==FxGrain)return material_fx_grain(r,c,pos,side);
    if(r->fxIndex+1<r->fxCount && pos==r->piece[r->fxIndex+1].start){
        // A release before a subdivision must never start another attack.
        if(r->release){r->remaining=1;return 0;}
        r->fxIndex++;
    }
    const DubPiece*p=&r->piece[r->fxIndex];
    int t=pos-p->start,end=p->length-1;
    if(t>end)return 0;
    float fade=material_fx_fade(fminf(t*(1.f/36),(end-t)*(1.f/92)));
    if(r->fxMode==FxCatch)return c->data[t<=end/2?t:end-t]*fade;
    int back=(r->fxReverse>>r->fxIndex)&1;
    float u=back?end-t:t;
    float drift=u*p->sweep,rate=p->rate+2*drift;
    float y=material_fx_read(c,u*(p->rate+drift),rate);
    if(back){
        // Keep consonants on the beat, then blend into the reversed window.
        float lead=fminf(480,.25f*p->length);
        if(t<lead)y=c->data[t]+material_fx_fade(t/lead)*(y-c->data[t]);
    }
    if(r->fxMode==FxBrake)fade*=material_fx_fade(rate*3.f);
    return y*fade*p->gain;
}
