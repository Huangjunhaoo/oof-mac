#pragma once
// Shared stereo controls at 48 kHz. The panel stores percentages, dB in
// tenths and time in musical steps. The audio thread owns all ramp state.
typedef struct {int lo,hi,initial;} FXRange;
static const FXRange fxRanges[]={
    {-60,60,0},{-60,60,0},{-60,60,0},{0,100,70},
    {0,150,100},{0,110,100},{0,8,3},{0,100,50},
    {0,150,100},{5,60,27},{0,100,50},{0,100,50},
    {1,8,8},{1,16,8},{0,150,100},{25,150,100},{0,4,0},{0,100,100},
    {0,150,100},{0,150,100},{0,150,100},{0,100,50},{5,80,22},{25,150,100},
    [FXModRate-FXLow]={5,1200,45}, [FXModDepth-FXLow]={0,100,0},
    [FXSpaceMode-FXLow]={0,7,0}, [FXSpaceColor-FXLow]={0,100,0}, [FXSpaceColorType-FXLow]={0,7,0},
    [FXEchoColor-FXLow]={0,100,0}, [FXEchoColorType-FXLow]={0,7,0},
    [FXResMode-FXLow]={0,9,0}, [FXResRoot-FXLow]={0,11,0}, [FXResScale-FXLow]={0,5,0},
    [FXResDensity-FXLow]={0,100,75}, [FXResRange-FXLow]={1,3,2}, [FXResDivision-FXLow]={0,3,2},
    [FXResColor-FXLow]={0,4,0}, [FXResLevel-FXLow]={0,150,60},
    [RouteResonate-FXLow]={RouteA,RouteBoth,RouteBoth}, [ResonateGate-FXLow]={0,1,0},
    [FXResOctave-FXLow]={-2,2,0}
};
_Static_assert(sizeof fxRanges/sizeof *fxRanges==ControlLast-FXLow+1,"FX parameter count");
int sprout_fx_default(int key){
    if(key>=RouteThin && key<=RouteLast)return RouteBoth;
    return key>=FXLow && key<=ControlLast ? fxRanges[key-FXLow].initial:0;
}
typedef struct {float value,target,step;int left;} FXRamp;
static inline void fx_target(FXRamp*p,float target,int reset){
    if(reset){*p=(FXRamp){target,target,0,0};return;}
    if(target!=p->target){
        p->target=target;p->left=480;
        p->step=(target-p->value)/480.f;
    }
}
static inline float fx_next(FXRamp*p){
    if(p->left){
        if(--p->left)p->value+=p->step;
        else p->value=p->target;
    }
    return p->value;
}
typedef struct {float low[2],upper[2],input,output,trim;} ToneState;
typedef struct {
    FXRamp band[3],smart,spaceLevel,open,distance,spaceTone,
           voice,drum,width,roomTone,attack,strength;
    ToneState eq;
    float roomFilter[2];
} FXBus;
static void fx_controls(FXBus*f,const _Atomic int*v,int reset){
    if(reset)memset(f,0,sizeof *f);
    for(int i=0;i<3;i++){
        int db=v[FXLow+i];
        fx_target(f->band+i,db ? exp2f(db*.0166096405f)-1.f:0.f,reset);
    }
    fx_target(&f->smart,v[FXSmart]*.01f,reset);
    fx_target(&f->spaceLevel,v[FXSpaceLevel]*.01f,reset);
    fx_target(&f->open,27.f/v[FXOpen],reset);
    fx_target(&f->distance,(v[FXDistance]-50)*.01f,reset);
    fx_target(&f->spaceTone,(v[FXSpaceTone]-50)*.016f,reset);
    fx_target(&f->voice,v[FXVoice]*.01f,reset);
    fx_target(&f->drum,v[FXDrum]*.01f,reset);
    fx_target(&f->width,v[FXRoomWidth]*.01f,reset);
    fx_target(&f->roomTone,(v[FXRoomTone]-50)*.016f,reset);
    fx_target(&f->attack,22.f/v[FXAttack],reset);
    fx_target(&f->strength,v[FXStrength]*.01f,reset);
}
static inline float fx_lean(float x,float*state,float tilt){
    *state+=.32f*(x-*state);
    if(fabsf(*state)<1.e-20f)*state=0;
    return tilt ? x+tilt*(x-*state):x;
}
// Complementary shelves at 180 Hz and 4.2 kHz. Compute the middle band
// as a residual so neutral settings have no phase or amplitude error.
// Trapezoidal one-poles stay warm while bypassed, including during throws.
static inline float fx_split(float x,float*mem,float k){
    float v=(x-*mem)*k,y=v+*mem;
    *mem=y+v;
    if(fabsf(*mem)<1.e-20f)*mem=0;
    return y;
}
static inline void fx_eq(FXBus*f,float*left,float*right){
    ToneState*s=&f->eq;
    float lo=fx_next(f->band),mid=fx_next(f->band+1),hi=fx_next(f->band+2);
    float smart=fx_next(&f->smart);
    float x[2]={*left,*right},y[2];
    for(int i=0;i<2;i++){
        float bass=fx_split(x[i],s->low+i,.01164432f);
        float upper=fx_split(x[i],s->upper+i,.21998655f);
        y[i]=x[i]+lo*bass+mid*(upper-bass)+hi*(x[i]-upper);
    }
    if(!lo&&!mid&&!hi){s->input=s->output=s->trim=0;return;}
    // Measure what these particular drums gained over ~220 ms. Only
    // compensate boosts, never bring up the noise floor after a cut.
    float before=x[0]*x[0]+x[1]*x[1],after=y[0]*y[0]+y[1]*y[1];
    s->input+=.000095f*(before-s->input);
    s->output+=.000095f*(after-s->output);
    float reduce=0;
    if(s->output>1.e-8f && s->output>s->input)
        reduce=.67f*smart*(1.f-sqrtf(s->input/s->output));
    s->trim+=.00048f*(reduce-s->trim);
    if(s->input<1.e-20f)s->input=0;
    if(s->output<1.e-20f)s->output=0;
    if(s->trim<1.e-15f)s->trim=0;
    float gain=1.f-s->trim;
    // Leave existing hot material alone. Ease only added peaks into the
    // remaining headroom and apply the same factor on left and right.
    float peak=gain*fmaxf(fabsf(y[0]),fabsf(y[1]));
    float base=fmaxf(.84f,fmaxf(fabsf(x[0]),fabsf(x[1])));
    if(peak>base){
        float room=fmaxf(0,.99f-base),extra=peak-base;
        gain*=(base+room*extra/(room+extra))/peak;
    }
    *left=gain*y[0];*right=gain*y[1];
}
