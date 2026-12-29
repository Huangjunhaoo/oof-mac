#pragma once
// Per-hit decisions, after variation and before monitor/export. All taps
// share one immutable input history per reader. No feedback or extra hits.
enum { SpreadPan=1, SpreadChorus=2, SpreadVibrato=4, SpreadDouble=8 };
_Static_assert(!(SpreadFrames&(SpreadFrames-1)) && SpreadFrames>=4096,"Spread ring capacity");

static inline SpreadOsc spread_lfo(double hz,double phase){
    double step=6.283185307179586*hz/SR;
    return (SpreadOsc){cos(phase),sin(phase),cos(step),sin(step)};
}
static inline void spread_advance(SpreadOsc*o){
    double x=o->x,y=o->y;
    o->x=x*o->cosine-y*o->sine;
    o->y=y*o->cosine+x*o->sine;
}
// Group starts stay closer to the centre. Only offbeats can trigger
// the longer double. Unmetered hits have all three flags clear.
typedef struct { float room; int wide,limit; } SpreadPhrase;
static inline SpreadPhrase spread_phrase(int head,int group,int beat){
    return (SpreadPhrase){.room=head?.36f:group?.62f:1.f,.wide=!head && !group && !beat};
}

// Each hit keeps its lead effect and its side as the amount increases.
static inline int spread_natural_stack(unsigned seed,float x,int role){
    int draw=(int)(3.*rnd(seed,412));
    int lead=draw==0?SpreadPan:draw==1?SpreadChorus:SpreadVibrato;
    if(rnd(seed,440)<(role==1?.14:.075))lead=SpreadDouble;
    int mask=lead;
    if(rnd(seed,441)<.37f+.54f*x)mask|=SpreadPan;
    float top=x*x*x;
    if(rnd(seed,442)<(lead==SpreadPan?.25f*x:.12f*top))mask|=SpreadChorus;
    if(rnd(seed,443)<(lead==SpreadPan?.12f*x:.095f*top))mask|=SpreadVibrato;
    if(rnd(seed,444)<(.04f*x+.18f*top))mask|=SpreadDouble;
    return mask;
}
static inline float spread_ease(float x){
    x=fminf(1.f,fmaxf(0.f,x));
    return x*x*(3.f-2.f*x);
}
static inline void material_spread_begin(Material*m,DubReader*r,unsigned percent,unsigned seed,
                                         SpreadPhrase phrase){
    if(!percent)return;
    float x=.01f*(percent>100?100:percent);
    SpreadReader*s=&r->spread;
    int held=r->slot->role==MaterialLong;
    float bass=r->slot->bass;
    s->kind=spread_natural_stack(seed,x,r->slot->role);
    float pos=(float)(2.*rnd(seed,413)-1.);
    float room=phrase.room;
    float pan=(s->kind&SpreadPan)?x*(1.42f-.42f*x)*pos*(1.40f-.60f*fabsf(pos))*room*(1-.56f*bass):0;
    // Keep the existing gains on downbeats, group starts and bass sounds.
    // Ease out the added width for slices with a mix of bass and treble.
    if((s->kind&SpreadPan) && room==1.f && bass<.30f){
        float light=spread_ease((.30f-bass)/.25f);
        pan*=1.f+.18f*light*spread_ease(x*1.65f);
        // Only the furthest draws reach a speaker. Reserve the opposite
        // side for any hit that can grow a doubler as the dial rises.
        float edge=fabsf(pos)-1.f+(phrase.wide?.20f:.105f)*(x-.31f);
        if(edge>0 && !(spread_natural_stack(seed,1.f,r->slot->role)&SpreadDouble)){
            float push=light*spread_ease(edge/.022f);
            pan+=push*(copysignf(1.f,pos)-pan);
        }
        int span=r->remaining;
        if(phrase.limit>0 && span>phrase.limit)span=phrase.limit;
        // One crossing over the audible body, excluding effect tails.
        // Keep the original side and leave the last few ms at rest.
        if(held && span>=SR/8 && rnd(seed,450)<(.14f+.69f*x)*light){
            float travel=x*(1.42f-.42f*x)*light;
            float start=travel*(.53f+.34f*(float)rnd(seed,451));
            pan=copysignf(fmaxf(fabsf(pan),start),pos);
            float end=travel*(.65f+.30f*(float)rnd(seed,452));
            float target=-copysignf(fmaxf(.86f*fabsf(pan),end),pos);
            s->endLeft=sqrtf(1.f-target);s->endRight=sqrtf(1.f+target);
            s->glideRate=1.f/((span-1)*(.81f+.12f*(float)rnd(seed,453)));
        }
    }
    s->left=sqrtf(1-pan);s->right=sqrtf(1+pan);s->dry=1;
    if(s->kind==SpreadPan)return;
    s->line=2*held+(m->delayIndex[held]^=1);
    s->inputFrames=r->remaining;
    int tail=0;
    if(s->kind&SpreadChorus){
        float depth=x*(.69f+.31f*(float)rnd(seed,418))*(1-.34f*bass);
        s->chorusDepth=depth;
        s->chorusSweep=74.f+166.f*depth;
        s->chorus=spread_lfo(.65+1.02*rnd(seed,414),6.283185307179586*rnd(seed,415));
        s->chorusGain=.50f*depth;
        s->dry=1.f-.89f*s->chorusGain;
        tail=870;
    }
    if(s->kind&SpreadVibrato){
        float depth=x*(.55f+.45f*(float)rnd(seed,419))*(1-.58f*bass);
        if(s->kind&SpreadChorus)depth*=.46f;
        s->vibratoDepth=depth;
        s->vibratoFrames=98.f*depth;
        s->vibrato=spread_lfo(5.1+1.6*rnd(seed,416),0);
        int extra=2+(int)ceilf(196.f*depth);
        if(extra>tail)tail=extra;
    }
    if(s->kind&SpreadDouble){
        // Keep a single attack. A supporting voice is closer and quieter
        // than a featured double, especially under a moving chorus.
        int support=s->kind&(SpreadChorus|SpreadVibrato);
        float amount=x*(.48f+.52f*(float)rnd(seed,420));
        s->doubleDepth=amount;
        float ms=support?16.f+6.f*rnd(seed,422):12.f+13.f*rnd(seed,422);
        if(!support && phrase.wide && bass<.4f && x>.76f && rnd(seed,421)<.72f*(x-.76f))
            ms=30.f+9.f*rnd(seed,422);
        s->doubleDelay=ms*(.001f*SR);
        float cents=(rnd(seed,424)<.5?-1.f:1.f)*(2.5f+(2.f+3.f*x)*rnd(seed,423));
        float span=s->inputFrames+SpreadFrames;
        s->doubleRate=fminf(1+(s->doubleDelay-312.f)/span,
            fmaxf(1-(SpreadFrames-4.f-s->doubleDelay)/span,exp2f(cents/1200.f)));
        int extra=2+(int)ceil(s->doubleDelay+s->inputFrames*(1./s->doubleRate-1.));
        if(extra>tail)tail=extra;
        float side=(pos<0?1.f:-1.f)*(.32f+.49f*rnd(seed,426))*(1-.55f*bass);
        float gain=amount*(support?.28f:.55f)*(1-.58f*bass)*(.65f+.35f*room);
        float trim=1.f/sqrtf(1.f+gain*gain);
        s->dry*=trim;s->chorusGain*=trim;
        s->doubleLeft=gain*trim*sqrtf(1-side);
        s->doubleRight=gain*trim*sqrtf(1+side);
    }
    r->remaining+=tail;
}

static inline float spread_read(const float*p,int age,float delay){
    if(delay<0)delay=0;
    int n=(int)delay,i=age-n;
    if(i<0)return 0;
    float t=delay-n;
    float a=p[i&(SpreadFrames-1)],b=i?p[(i-1)&(SpreadFrames-1)]:0;
    return a+(b-a)*t;
}
static inline float material_spread_next(Material*m,DubReader*r,float*side){
    SpreadReader*s=&r->spread;
    float mid,left,right;
    int t=s->age++;
    float gl=s->left,gr=s->right;
    if(s->glideRate){
        // Ease the gain pair and normalize it at each sample. Endpoints
        // can be fully left or right without a level dip in the centre.
        float u=spread_ease(t*s->glideRate);
        gl+=u*(s->endLeft-gl);gr+=u*(s->endRight-gr);
        float norm=sqrtf(2.f/(gl*gl+gr*gr));
        gl*=norm;gr*=norm;
    }
    if(s->kind==SpreadPan){
        mid=material_fx_sample(r,side);
        left=(mid+*side)*gl;right=(mid-*side)*gr;
    }else{
        SpreadLine*line=&m->delays[s->line];
        int at=t&(SpreadFrames-1),fadeFrames=r->remaining;
        float width=0;
        mid=t<s->inputFrames ? material_fx_sample(r,&width):0;
        if(r->release && r->remaining<fadeFrames){
            // A cancelled repeat must not launch its next sub-attack.
            // Keep fading samples already on the delay lines.
            s->inputFrames=t;r->remaining=fadeFrames;
        }
        line->mid[at]=mid;line->side[at]=width;
        if(s->kind&SpreadVibrato){
            float delay=s->vibratoFrames*(1.f-(float)s->vibrato.x);
            mid=spread_read(line->mid,t,delay);
            width=spread_read(line->side,t,delay);
            spread_advance(&s->vibrato);
        }
        left=(mid+width)*s->dry;right=(mid-width)*s->dry;
        if(s->kind&SpreadChorus){
            float sweep=(float)s->chorus.x*s->chorusSweep;
            left+=s->chorusGain*spread_read(line->mid,t,624+sweep);
            right+=s->chorusGain*spread_read(line->mid,t,624-sweep);
            spread_advance(&s->chorus);
        }
        left*=gl;right*=gr;
        if(s->kind&SpreadDouble){
            float delay=s->doubleDelay+(1-s->doubleRate)*(t-s->doubleDelay);
            float copy=spread_read(line->mid,t,delay);
            left+=copy*s->doubleLeft;right+=copy*s->doubleRight;
        }
    }
    *side=(left-right)*.5f;
    return (left+right)*.5f;
}
