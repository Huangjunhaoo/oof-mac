#pragma once
static uint32_t mix(uint32_t);
// Playback-only adaptation of the Cosmos rhythmic programs R2/R3 and
// R7/R8. All positions refer to this one phrase, never the master bus.
// The A transport drives segment boundaries even during a reverse or
// half-speed event. Neither feedback nor overdub touches the saved PCM.
static inline double phrase_wrap(double x,double size){
    return x>=size || x<0 ? x-size*floor(x/size):x;
}
static inline float phrase_window(double x,double length,double fade){
    double edge=fmin(fade,.20*length);
    return edge>0?(float)fmax(0,fmin(1,fmin(x,length-x)/edge)):0;
}
// One bounded scratch buffer per take, allocated at load time. Only the
// pre-fader, pre-Cosmos phrase enters it. A future slice on the first lap
// reads its original PCM until the normal phrasing engine has played it.
static inline void phrase_store(LoopTake*t,PhraseMotion*m,double phase,Pair dry){
    int n=t->memory,index=(int)fmin(n-1,floor(phase*n+1.e-7));
    float*l=t->pcm+2*t->frames,*r=l+n;
    int gap=index-m->last;
    // A transport jump must not expose stale samples or force unbounded
    // catch-up work on the audio callback. Read untouched PCM in the gap.
    if(gap>32 && index>=m->valid)m->valid=0;
    if(!m->valid || index<m->first)m->first=index;
    if(m->valid && gap>1 && gap<=32){
        for(int j=1;j<gap;j++){
            float f=j/(float)gap;
            l[m->last+j]=l[m->last]+f*(dry.l-l[m->last]);
            r[m->last+j]=r[m->last]+f*(dry.r-r[m->last]);
        }
    }
    l[index]=dry.l;r[index]=dry.r;m->last=index;
    if(index>=m->valid)m->valid=index+1;
}
static inline float phrase_sample(const LoopTake*t,const PhraseMotion*m,int side,double at,double speed){
    at=fmin(1.,fmax(0.,at));
    double pos=at*t->memory;
    if(pos>=m->first && (pos<=m->valid-1 || m->valid==t->memory)){
        const float*p=t->pcm+2*t->frames+side*t->memory;
        return warp_sample(p,t->memory,fmin(t->memory-1.,pos),speed*t->memory);
    }
    return warp_sample(t->pcm+side*t->frames,t->frames,fmin(t->frames-1.,at*t->frames),speed*t->frames);
}
// Same per-slice draw and two six-bit fader codes as the local R20/R10
// engine. Keep a complete cycle of draws so Q locks what is playing.
static void phrase_plan(PhraseMotion*m,unsigned seed,int count){
    unsigned r=seed?seed:0x64d21a73u;
    for(int i=0;i<count;i++){
        r^=r<<13;r^=r>>17;r^=r<<5;
        unsigned z=r^(r<<16),codes=z^(r>>10);
        PhraseSlice*s=&m->slice[i];
        s->left=count==8?(r>>13)&7u:((r&65535u)*49151u)>>29;
        s->right=count==8?r>>29:((r>>16)*49151u)>>29;
        s->a=codes&63;s->b=(codes>>6)&63;
        s->repeat=1u<<(((r^(r>>7))+2u)&3);
        s->reverse=(z>>28)>=14;
        s->slow=((z>>20)&255)<12;
    }
}
static inline float phrase_glitch(const LoopTake*t,const PhraseMotion*m,const PhraseSlice*s,
                                  int side,double progress,int count,double inc,int drift,
                                  float*cursor){
    int code=side?s->b:s->a,index=side?s->right:s->left;
    int fast=(((s->a^s->b)>>(side?3:0))&7)==6;
    double rate=drift>50 && s->slow?.5:1.;
    double u=progress*rate;
    double step=inc*count*rate;
    if(s->reverse)u=fmax(0.,1.-step-u);
    double v=fast?phrase_wrap(2*u,1):u;
    double sub=1./s->repeat,w=phrase_wrap(u,sub);
    double mainAt=(index+v)/count,subAt=(index+w)/count;
    float blend=code>=58?1.f:code>=41 && code<=46?(float)u:
                code>=21 && code<=26?(float)(1-u):0.f;
    *cursor=(float)(blend>.5f?subAt:mainAt);
    if(code<4)return 0;
    double fade=200.*inc*count;
    float a=phrase_sample(t,m,side,mainAt,inc*rate*(fast?2:1));
    if(fast)a*=phrase_window(v,1,fade*2);
    float b=blend>0?phrase_sample(t,m,side,subAt,inc*rate)*phrase_window(w,sub,fade):0;
    if(code>=58)b*=.70f;
    return (a*(1-blend)+b*blend)*phrase_window(progress,1,fade);
}
static inline Pair phrase_effect(PhraseLoop*b,Pair dry,Pair normal){
    PhraseMotion*m=&b->motion;
    LoopTake*t=b->active;
    int mode=(int)((b->settings>>37)&7);
    double inc=(b->last-b->first)/(double)b->span/t->frames;
    double phase=fmax(0,fmin(1.-1.e-12,b->first/(double)t->frames+b->pulse*inc));
    // Hold the transport phase while switching. On entry into a split
    // mode, position the short head relative to the current long one.
    if(m->mode!=mode){
        m->mode=mode;m->lap=0;m->needPlan=1;
        m->bridge=m->started?192:0;m->from=m->lastOut;
        b->viewDirty=1;
    }
    m->started=1;
    phrase_store(t,m,phase,dry);
    Pair out=normal;
    if(mode==LoopSeven || mode==LoopThree){
        int den=mode==LoopSeven?8:4,num=den-1;
        double ratio=num/(double)den;
        double x=phrase_wrap(phase+(m->lap%num)/(double)den,ratio);
        m->pos=phase;m->second=x;m->lo=0;m->hi=1;
        // Full-length left is the original phrase, completely unchanged.
        // Right plays the first fraction at the very same speed.
        if(!m->lap && phase<ratio)out.r=normal.r;
        else out.r=phrase_sample(t,m,1,x,inc)*b->gain;
        double fade=fmin(.05*ratio,144.*inc);
        out.r*=fminf(1.f,(float)((ratio-x)/fade));
        if(m->lap || phase>=ratio)out.r*=fminf(1.f,(float)(x/(24.*inc)));
    }else if(mode==LoopGlitch8 || mode==LoopGlitch6){
        int count=mode==LoopGlitch8?8:6;
        if(m->needPlan){
            phrase_plan(m,mix(b->seed+0x9637bu+m->lap*0x9e3779b9u),count);
            m->needPlan=0;
        }
        double pos=phase*count;
        int slot=(int)pos,drift=(b->settings>>21)&127;
        const PhraseSlice*s=m->slice+slot;
        out.l=b->gain*phrase_glitch(t,m,s,0,pos-slot,count,inc,drift,&m->pos);
        out.r=b->gain*phrase_glitch(t,m,s,1,pos-slot,count,inc,drift,&m->second);
        m->lo=s->left/(float)count;m->hi=(s->left+1.f)/count;
    }
    if(m->bridge){
        float f=(float)m->bridge--/192.f;
        f=f*f*(3-2*f);
        out.l+=f*(m->from.l-out.l);out.r+=f*(m->from.r-out.r);
    }
    m->lastOut=out;
    return out;
}

