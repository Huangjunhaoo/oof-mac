// Transparent drum bus at 48 kHz. Only the side chain is filtered.
// Each stereo frame receives a single linear gain, with no look-ahead,
// sample delay, saturation, DC filter on the music or independent pan motion.
#include "Glue.h"
#include <algorithm>
#include <cmath>
#include <new>

struct SproutGlue {
    float lowL=0,lowR=0;
    float detector=0,slow=0,reduction=0,recovery=0;
    float depth=0,trim=0;
    unsigned tick=0;
    float goal=0,trimGoal=0;
    bool active=false;
};
extern "C" SproutGlue* glue_create(){return new(std::nothrow) SproutGlue{};}
extern "C" void glue_destroy(SproutGlue* g){delete g;}
extern "C" void glue_reset(SproutGlue* g){if(g && g->active)*g=SproutGlue{};}

static inline float smooth(float x){return x*x*(3.f-2.f*x);}
static inline float clean(float x){return std::fabs(x)<1.e-20f ? 0.f:x;}
extern "C" void glue_delta(SproutGlue *g,float l,float r,float target,float attackScale,float strength,float *dl,float *dr){
    *dl=*dr=0;
    if(!g || (!g->active && target==0.f))return;
    if(!std::isfinite(l+r+target)){glue_reset(g);return;}
    g->active=true;
    // Smooth the full wet/dry travel independently of detector history.
    g->depth+=0.0026f*(target-g->depth);
    if(!target && g->depth<0.00001f){glue_reset(g);return;}
    // A 76 Hz first-order sidechain shelf reduces kick-driven gain rides.
    g->lowL=clean(g->lowL+0.00989906f*(l-g->lowL));
    g->lowR=clean(g->lowR+0.00989906f*(r-g->lowR));
    float x=l-0.78f*g->lowL,y=r-0.78f*g->lowR;
    float p=(x*x+y*y)*0.5f;
    g->detector=clean(g->detector+0.004158f*(p-g->detector));  // 5 ms RMS
    g->slow=clean(g->slow+0.000087f*(p-g->slow));              // musical body
    if((g->tick++ & 15)==0){
        // 12 dB knee around -26 dBFS. Above the knee, 1.35:1,
        // approaching a soft ceiling of 3.2 dB on the hottest hits.
        float over=10.f*std::log10(std::max(g->detector,1.e-12f))+26.f;
        float above=over<=-6.f ? 0.f:over>=6.f ? over:(over+6.f)*(over+6.f)/24.f;
        g->goal=3.2f*std::tanh(above*(0.26f/3.2f));
        // Broad program-dependent trim. No lift of a quiet room or noise.
        float body=10.f*std::log10(std::max(g->slow,1.e-12f));
        g->trimGoal=1.52f*smooth(std::clamp((body+38.f)/23.f,0.f,1.f));
    }
    // 22 ms attack. Fast recovery between isolated notes blends into a
    // slower release for dense passages so ambience never snaps forward.
    float attack=g->goal>g->reduction ? 0.00094652f*attackScale:0.00022399f;
    g->reduction=clean(g->reduction+attack*(g->goal-g->reduction));
    float recovery=g->goal>g->recovery ? 0.000630f*attackScale:0.00008333f;
    g->recovery=clean(g->recovery+recovery*(g->goal-g->recovery));
    g->trim=clean(g->trim+0.000155f*(g->trimGoal-g->trim));
    float gr=0.67f*g->reduction+0.33f*g->recovery;
    float delta=std::exp2((g->trim-gr)*strength*0.166096405f)-1.f;
    // Parallel blend in amplitude, not in dB. Do not move the stereo image
    // when one channel is close to the existing output ceiling.
    float change=delta*g->depth;
    float peak=std::max(std::fabs(l),std::fabs(r));
    if(change>0 && peak>0.81f){
        float t=std::clamp((peak-0.81f)/0.18f,0.f,1.f);
        change*=1.f-smooth(t);
        if(peak>0.85f)change=std::min(change,std::max(0.f,(0.99f-peak)/peak));
    }
    *dl=change*l;*dr=change*r;
}
