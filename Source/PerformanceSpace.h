#pragma once
#include <stddef.h>
#include "SpaceColor.h"

// D has a separate return for each instrument. Releasing a digit changes
// the next send, not the delay lengths or envelope of a ringing hit.
enum { DClassic, DFront, DRear, DRoom, DHall, DSpring, DPlate, DGate, DCount };
typedef struct {int model,time,level,distance,tone,color,colorType;} SpacePatch;
static inline SpacePatch space_patch(const _Atomic int*v){
    return (SpacePatch){v[FXSpaceMode],v[FXOpen],v[FXSpaceLevel],v[FXDistance],v[FXSpaceTone],v[FXSpaceColor],v[FXSpaceColorType]};
}
// A press shorter than one callback carries its own settings even if
// the digit has already returned to the base tone.
static inline uint64_t space_pack(SpacePatch a){
    return a.model | (a.time<<8) | (a.level<<16) | ((uint64_t)a.distance<<24) | ((uint64_t)a.tone<<32) | ((uint64_t)a.color<<40) | ((uint64_t)a.colorType<<48);
}
static inline SpacePatch space_unpack(uint64_t p){
    return (SpacePatch){p&255,(p>>8)&255,(p>>16)&255,(p>>24)&255,(p>>32)&255,(p>>40)&255,(p>>48)&255};
}
typedef struct {
    int first,step,pre,delay[8];
    float hp,air,damp,scatter,width,early,late;
} DShape;
static const DShape dShapes[DCount]={
    // First wall, spacing of reflections, diffuser predelay, then round
    // trips at 48 kHz. Close walls stay distinct from the tank.
    [DFront]={131, 53, 467,{439,509,601,701,787,887,991,1097},.016f,.66f,.63f,.57f,.56f,.57f,.31f},
    [DRear] ={248,161, 331,{1193,1423,1601,1889,2029,2237,2473,2687},.019f,.34f,.45f,.70f,.94f,.24f,.62f},
    [DRoom] ={ 83, 67, 149,{277,337,397,457,521,599,653,761},.012f,.58f,.60f,.62f,.93f,.41f,.46f},
    [DHall] ={511,227,1547,{1723,2017,2297,2551,2837,3163,3527,3967},.015f,.52f,.58f,.70f,1.06f,.30f,.58f},
    [DSpring]={0,0,0,{1511,1931},.032f,.48f,.54f,0,.73f,0,.73f},
    [DPlate]={211, 83, 661,{809,947,1087,1277,1409,1613,1847,2099},.025f,.72f,.73f,.74f,1.02f,.18f,.82f},
    [DGate] ={ 59, 47,  71,{293,367,419,491,587,683,757,863},.014f,.68f,.72f,.70f,1.0f,.26f,.45f}
};
typedef struct {
    DColorRack color;
    unsigned pos,valid;
    int time,live,life,hold,pressed,gate,lock;
    float weight[8],lp[8],bass[8],dc[2],air[2],shade[2],send,level,distance,tone;
    float peak,body,gateGain,dispersion[2][64];
    // Rings are lazy-cleared. No buffer clear or allocation at note-on.
    float input[2][4096],diffusion[2][4][512],line[8][4096];
    DColorHistory wet;
} DVoice;
static inline void d_clear(DVoice*v){memset(v,0,offsetof(DVoice,input));}
static void d_decay(DVoice*v,int model,int time){
    const DShape*p=dShapes+model;
    int frames=model==DGate?86400:4800*time;
    for(int j=0;j<8;j++)v->weight[j]=expf(-6.90775528f*p->delay[j]/frames);
    v->life=frames+frames/2+9600;
    v->time=time;
}
static inline float d_input(const DVoice*v,int ch,unsigned tap){
    return v->valid>=tap?v->input[ch][(v->pos-tap)&4095]:0;
}
static inline float d_scatter(DVoice*v,int ch,float x,float g,int model){
    static const unsigned length[2][4]={{47,131,251,461},{61,107,283,409}};
    for(int j=0;j<4;j++){
        unsigned n=length[ch][j];
        if(model==DFront || model==DRoom || model==DGate)n=(n>>1)|1;
        float*b=v->diffusion[ch][j];
        float y=(v->valid>=n?b[(v->pos-n)&511]:0)-g*x;
        b[v->pos&511]=x+g*y;
        x=y;g=-g;
    }
    return x;
}
static inline float d_wall(DVoice*v,const DShape*p,int c){
    int a=p->first+c*29,n=p->step+(c?7:0);
    return .72f*d_input(v,c,a)+.46f*d_input(v,1-c,a+2*n)
          -.39f*d_input(v,c,a+3*n)+.31f*d_input(v,1-c,a+5*n)
          +.25f*d_input(v,c,a+7*n)-.19f*d_input(v,1-c,a+11*n);
}
static inline float d_loss(DVoice*v,int j,float x,float damp){
    v->lp[j]+=damp*(x-v->lp[j]);
    v->bass[j]+=.006f*(v->lp[j]-v->bass[j]);
    return v->lp[j]-.45f*v->bass[j];
}
static inline void d_field(DVoice*v,const DShape*p,int model,float*left,float*right){
    float a=d_scatter(v,0,d_input(v,0,p->pre),p->scatter,model);
    float b=d_scatter(v,1,d_input(v,1,p->pre),p->scatter,model);
    float h[8];
    for(int j=0;j<8;j++){
        unsigned n=p->delay[j];
        const float*r=v->line[j];
        float x=0;
        if(model==DHall || model==DPlate || model==DRear){
            // Four samples of slow, decorrelated drift soften sustained rings.
            unsigned phase=v->pos*(15113u+2690u*j)+0x9e3779b9u*j;
            float u=(phase>>8)*(1.f/8388608.f)-1.f;
            float offset=4.f+15.f*u*(1.f-fabsf(u));
            int i=(int)offset;n+=i;
            if(v->valid>=n){
                unsigned k=v->pos-n;
                float y=v->valid>n?r[(k-1)&4095]:0;
                x=r[k&4095]+(offset-i)*(y-r[k&4095]);
            }
        }else if(v->valid>=n)x=r[(v->pos-n)&4095];
        h[j]=d_loss(v,j,x,p->damp);
    }
    float l=(h[0]-h[1]+h[2]+h[3]-h[4]+h[5]-h[6]-h[7])*.35355339f;
    float r=(h[0]+h[1]-h[2]+h[3]+h[4]-h[5]-h[6]-h[7])*.35355339f;
    // Normalized Hadamard feedback, independent stereo input projections.
    for(int j=0;j<8;j++)h[j]*=v->weight[j];
    for(int s=1;s<8;s*=2)for(int base=0;base<8;base+=2*s){
        for(int j=base;j<base+s;j++){
            float x=h[j],y=h[j+s];h[j]=x+y;h[j+s]=x-y;
        }
    }
    const float in[]={a,b,-a,b,b,-a,-b,-a};
    for(int j=0;j<8;j++)v->line[j][v->pos&4095]=.35355339f*h[j]+.5f*in[j];
    float early=p->early*(1.f-.66f*v->distance),late=p->late*(1.f+.74f*v->distance);
    *left=early*d_wall(v,p,0)+late*l;
    *right=early*d_wall(v,p,1)+late*r;
}
// The pickup sees the first transit and each return. Cascaded allpasses
// delay low partials more than highs. The rotation couples the two springs
// without adding energy.
static inline void d_spring(DVoice*v,const DShape*p,float*left,float*right){
    // Only the spring color drives the coil itself. Fade this excitation
    // separately from the return so its original response stays intact.
    DColorRack*rack=&v->color;
    DColor*driver=rack->type==DSpring?&rack->active:&rack->old;
    float prior=d_old_weight(rack);
    float mix=rack->type==DSpring?1.f-prior:rack->previous==DSpring?prior:0;
    float back[2],coil[2],m=driver->mix*mix;
    for(int c=0;c<2;c++){
        unsigned n=p->delay[c];
        float x=v->valid>=n?v->line[c][(v->pos-n)&4095]:0;
        back[c]=v->weight[c]*d_loss(v,c,x,p->damp);
    }
    for(int c=0;c<2;c++){
        float x=.96f*back[c]+(c?-.28f:.28f)*back[1-c];
        x+=.80f*d_input(v,c,277+c*113)+.20f*d_input(v,1-c,311+c*113);
        if(m>0){
            float kick=d_input(v,c,277+c*113)+.68f*d_input(v,1-c,2351+c*607);
            x+=m*(.075f*d_drive(driver->previous+c,kick,10.f+14.f*m)-.38f*d_input(v,c,277+c*113));
        }
        float*mem=v->dispersion[c];
        for(int j=0;j<56+c*8;j++){
            float g=j<38?.83f:.63f;
            float y=mem[j]-g*x;
            mem[j]=x+g*y;
            x=y;
        }
        v->line[c][v->pos&4095]=x;
        coil[c]=x;
    }
    float gain=p->late*(1.f+.5f*v->distance);
    *left=gain*(coil[0]+.21f*coil[1]);*right=gain*(coil[1]+.21f*coil[0]);
}
// The gate counts quarter-note beats from each attack, not from key-up.
// The detector is on the send, never on the reverb's own tail.
static inline float d_gate(DVoice*v,float input,int bpm10){
    v->peak=fmaxf(input,v->peak*.998f);
    v->body+=.0006f*(v->peak-v->body);
    if(v->lock)v->lock--;
    if(!v->lock && input>.002f+1.7f*v->body){
        // Count from the dry attack. The common pre-trigger ring is 1024 frames.
        v->gate=(int)fmaxf(1056.f,1440000.f*v->time/fmaxf(100,bpm10)-1024.f);
        v->lock=3360;
    }
    if(!v->gate)return v->gateGain=0;
    float u=fminf(1.f,v->gate--/864.f);
    v->gateGain=fminf(v->gateGain+1.f/96.f,u*u*(3.f-2.f*u));
    return v->gateGain;
}
// The original pairings keep their exact taps. For a different pairing,
// tap the uncolored stereo return. This also works for the convolution
// and the springs, which don't have a full eight-line feedback matrix.
typedef struct {
    const float (*ring)[4096];
    unsigned pos,valid;
} DRead;
static inline float d_tap(DRead tap,int ch,unsigned n){
    return tap.valid>=n?tap.ring[ch][(tap.pos-n)&4095]:0;
}
static inline float d_octave(DRead tap,const DVoice*hall,int ch){
    unsigned pos=hall?hall->pos:tap.pos,valid=hall?hall->valid:tap.valid;
    unsigned phase=(pos+ch*509u)&2047u;
    unsigned a=2976-phase,b=2976-(phase^1024u);
    float u=1.f-fabsf(phase*(1.f/1024.f)-1.f);
    float w=u*u*(3.f-2.f*u);
    const float*x=hall?hall->line[ch+1]:tap.ring[ch];
    const float*y=hall?hall->line[ch+5]:tap.ring[ch];
    unsigned i=(pos-a)&4095,j=(pos-b)&4095;
    // Short anti-alias filter ahead of the 2:1 read.
    float p=valid>a?.25f*(x[(i-1)&4095]+2.f*x[i]+x[(i+1)&4095]):0;
    float q=valid>b?.25f*(y[(j-1)&4095]+2.f*y[j]+y[(j+1)&4095]):0;
    return w*p+(1.f-w)*q;
}
static inline void d_paint(DColor*c,int type,int model,const DVoice*v,DRead tap,
                           float width,int bpm10,float*l,float*r){
    float m=c->mix;
    if(m<=0)return;
    if(type==DClassic){d_bloom(c,width,l,r);return;}
    if(type==model && v)tap=(DRead){v->input,v->pos,v->valid};
    float a=*l,b=*r,u=0,w=0;
    switch(type){
    case DFront: {
        // An overdriven close mic and one asymmetric slap.
        float x=a+.47f*d_tap(tap,1,1129),y=b+.47f*d_tap(tap,0,1453);
        a=.49f*x+.105f*d_drive(c->previous,x,9.f+16.f*m);
        b=.49f*y+.105f*d_drive(c->previous+1,y,9.f+16.f*m);
        break;
    }
    case DRear: {
        float pan=d_wave(c->phase,bpm10*(1.f/2400.f));
        d_modes(c,0,.5f*(d_tap(tap,0,1829)+d_tap(tap,1,1973)),&u,&w);
        a=1.56f*a+(.077f+.042f*pan)*d_drive(c->previous,u,3.8f);
        b=1.56f*b+(.077f-.042f*pan)*d_drive(c->previous+1,w,3.8f);
        break;
    }
    case DRoom:
        d_modes(c,1,.5f*(d_tap(tap,0,157)+d_tap(tap,1,197)),&u,&w);
        a=1.22f*a+.148f*d_drive(c->previous,u,4.4f)+.57f*d_tap(tap,1,1787);
        b=1.22f*b+.148f*d_drive(c->previous+1,w,4.4f)+.57f*d_tap(tap,0,2269);
        break;
    case DHall:
        a=1.27f*a+1.32f*d_octave(tap,model==DHall?v:NULL,0);
        b=1.27f*b+1.32f*d_octave(tap,model==DHall?v:NULL,1);
        break;
    case DSpring:
        // For other spaces, drive the pickup with the return and a
        // staggered reflection, without changing the room's feedback.
        if(model!=DSpring){
            float x=a+.68f*d_tap(tap,1,2351),y=b+.68f*d_tap(tap,0,2958);
            a+=m*(.075f*d_drive(c->previous,x,10.f+14.f*m)-.38f*a);
            b+=m*(.075f*d_drive(c->previous+1,y,10.f+14.f*m)-.38f*b);
        }
        d_modes(c,2,.5f*(a+b),&u,&w);
        a=.89f*a+.074f*d_drive(c->pickup,u,2.8f);
        b=.89f*b+.074f*d_drive(c->pickup+1,w,2.8f);
        break;
    case DPlate: {
        // Bipolar carriers a fifth apart. With a full throw, nearly all
        // the plate energy moves into upper and lower sidebands.
        float modL=d_wave(c->phase,147.f),modR=d_wave(c->phase+1,220.5f);
        a=(.18f+3.74f*modL)*a;
        b=(.18f+3.74f*modR)*b;
        break;
    }
    case DGate: {
        // 32 cycles per quarter, phase coherent across both channels.
        // The beat gate runs after the distortion, including its release.
        float carrier=d_wave(c->phase,bpm10*(32.f/600.f));
        float amount=.038f+.104f*carrier;
        a=.36f*a+amount*d_drive(c->previous,a,9.f+13.f*m);
        b=.36f*b+amount*d_drive(c->previous+1,b,9.f+13.f*m);
        break;
    }
    }
    *l+=m*(a-*l);
    *r+=m*(b-*r);
}
static inline void d_color(DColorRack*rack,DColorHistory wet,int model,const DVoice*v,
                            float width,int bpm10,float*l,float*r){
    unsigned i=rack->cursor&4095;
    wet[0][i]=*l;wet[1][i]=*r;
    DRead tap={wet,rack->cursor++,rack->valid};
    if(rack->valid<4096)rack->valid++;
    float left=*l,right=*r;
    d_paint(&rack->active,rack->type,model,v,tap,width,bpm10,l,r);
    if(rack->remaining){
        d_paint(&rack->old,rack->previous,model,v,tap,width,bpm10,&left,&right);
        float old=d_old_weight(rack);
        *l+=old*(left-*l);*r+=old*(right-*r);
        rack->remaining--;
    }
}
// A short tap passes one attack plus its body. Switching models while
// held closes the old send promptly, but its tank still rings out.
static inline void d_perform(DVoice*v,int model,int down,float inL,float inR,SpacePatch patch,int bpm10,float*l,float*r){
    const DShape*p=dShapes+model;
    int pressed=down && model==patch.model;
    if(model==patch.model){
        d_select(&v->color,patch.colorType,patch.color,v->live);
        if(v->time!=patch.time)d_decay(v,model,patch.time);
        float smoothing=v->live?.004f:1.f;
        v->level+=(patch.level*.01f-v->level)*smoothing;
        v->distance+=((patch.distance-50)*.01f-v->distance)*smoothing;
        v->tone+=((patch.tone-50)*.016f-v->tone)*smoothing;
    }
    if(pressed && !v->pressed)v->hold=5280;
    if(pressed && v->hold<1024)v->hold=1024;
    if(down && !pressed)v->hold=0;
    v->pressed=pressed;
    int feed=pressed || v->hold;
    if(v->hold)v->hold--;
    if(feed)v->live=v->life;
    v->send+=(feed-v->send)*(feed?.035f:.0028f);
    if(v->send<1e-7f)v->send=0;
    float in[2]={inL*v->send,inR*v->send};
    float gain=model==DGate?d_gate(v,fmaxf(fabsf(in[0]),fabsf(in[1])),bpm10):1.f;
    for(int c=0;c<2;c++){
        v->dc[c]+=p->hp*(in[c]-v->dc[c]);
        v->air[c]+=p->air*(in[c]-v->dc[c]-v->air[c]);
        v->input[c][v->pos&4095]=v->air[c];
    }
    float left,right;
    if(model==DSpring)d_spring(v,p,&left,&right);
    else d_field(v,p,model,&left,&right);
    d_color(&v->color,v->wet,model,v,.5f,bpm10,&left,&right);
    v->pos++;
    if(v->valid<4096)v->valid++;
    float mid=.5f*(left+right),side=.5f*(left-right)*p->width*(1.f+.31f*v->distance);
    gain*=v->level*fminf(1.f,--v->live/1440.f);
    *l+=fx_lean(mid+side,v->shade,v->tone)*gain;
    *r+=fx_lean(mid-side,v->shade+1,v->tone)*gain;
}
