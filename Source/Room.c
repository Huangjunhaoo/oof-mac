// Partitioned overlap-add, 48 kHz. The 1024-frame acoustic pre-delay
// belongs to the two reverb sends only. The main path never waits on it.
#include "Room.h"
#include <Accelerate/Accelerate.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
enum { HOP=1024, FFT_N=2*HOP, LOG_N=11, BINS=HOP+1 };
typedef struct {float re[BINS],im[BINS];} Spectrum;
typedef struct {float re[FFT_N],im[FFT_N];} Transform;
typedef struct {Spectrum side[2];} Filter;
typedef struct {int n;Filter*kernel;} Zone;
struct RoomIR {Zone z[2];};
typedef struct {
    float send[HOP];
    int head,used;
    Spectrum*history;
} Source;
struct Room {
    const RoomIR*ir;
    Source source[2];
    FFTSetup plan;
    int i;
    Transform tmp,sum[2];
    float output[2][HOP],tail[2][HOP];
    float bass,air,farLP,fast,slow;
    float band[2],bandShape[2],clean,body;
};
static void transform(FFTSetup plan,Transform*t,FFTDirection direction){
    DSPSplitComplex s={t->re,t->im};
    vDSP_fft_zip(plan,&s,1,LOG_N,direction);
}
static void forward(FFTSetup plan,Transform*t,Spectrum*out){
    transform(plan,t,FFT_FORWARD);
    memcpy(out->re,t->re,sizeof out->re);
    memcpy(out->im,t->im,sizeof out->im);
}
static inline float curve(float x){
    float u=fminf(1.f,fmaxf(0.f,x));
    return u*u*(3-2*u);
}
static inline float window(int i,int count,int distant){
    float t=i*(1.f/48000.f);
    // Discard the direct impulse. The two paths are tapered in the time
    // domain once, without automating the gain of already sounding tails.
    if(!distant)return curve((t-.003f)/.009f)*(1-curve((t-.080f)/.104f));
    return curve((t-.055f)/.120f)*curve((count-i)/21600.f);
}
static int make_zone(Zone*z,FFTSetup plan,Transform*t,const float*l,const float*r,int n,int far){
    if(!l||!r||n<9600)return 0;
    int max=far ? 312000:9120;
    if(n>max)n=max;
    double energy=0;
    for(int i=0;i<n;i++){
        double w=window(i,n,far);
        energy+=.5*w*w*(l[i]*l[i]+r[i]*r[i]);
    }
    if(!isfinite(energy)||energy<1.e-10)return 0;
    float norm=(float)(1./sqrt(energy));
    z->n=(n+HOP-1)/HOP;
    z->kernel=calloc(z->n,sizeof(Filter));
    if(!z->kernel)return 0;
    // Model high-frequency absorption along the late paths, using the
    // actual time-of-flight of each reflection. The first space stays intact.
    // Filter state is continuous over FFT partition boundaries.
    float air[2]={0},body[2]={0},bass[2]={0};
    for(int block=0;block<z->n;block++)for(int ch=0;ch<2;ch++){
        const float*x=ch?r:l;
        memset(t,0,sizeof *t);
        int base=block*HOP;
        for(int k=0;k<HOP && k+base<n;k++){
            int at=base+k;
            float sample=x[at]*window(at,n,far)*norm;
            if(far){
                float age=at*(1.f/48000.f);
                float hz=485.f+3550.f/(1.f+age*4.0f);
                float k1=1.f-expf(-.000130899694f*hz);
                float k2=1.f-expf(-.000130899694f*hz*1.47f);
                bass[ch]+=.016f*(sample-bass[ch]);
                air[ch]+=k1*(sample-.84f*bass[ch]-air[ch]);
                body[ch]+=k2*(air[ch]-body[ch]);
                sample=body[ch];
            }
            t->re[k]=sample;
        }
        forward(plan,t,&z->kernel[block].side[ch]);
    }
    return 1;
}
RoomIR* sprout_ir_new(const float*al,const float*ar,int na,const float*bl,const float*br,int nb){
    RoomIR*ir=calloc(1,sizeof *ir);
    FFTSetup plan=vDSP_create_fftsetup(LOG_N,kFFTRadix2);
    Transform*t=malloc(sizeof *t);
    int ok=ir&&plan&&t&&make_zone(&ir->z[0],plan,t,al,ar,na,0)
                     &&make_zone(&ir->z[1],plan,t,bl,br,nb,1);
    free(t);
    if(plan)vDSP_destroy_fftsetup(plan);
    if(!ok){sprout_ir_free(ir);return NULL;}
    return ir;
}
void sprout_ir_free(RoomIR*ir){
    if(ir){free(ir->z[0].kernel);free(ir->z[1].kernel);free(ir);}
}
Room* room_create(const RoomIR*ir){
    if(!ir)return NULL;
    Room*r=calloc(1,sizeof *r);
    if(!r)return NULL;
    r->ir=ir;
    r->plan=vDSP_create_fftsetup(LOG_N,kFFTRadix2);
    if(!r->plan){room_dispose(r);return NULL;}
    for(int j=0;j<2;j++){
        size_t size=ir->z[j].n*sizeof(Spectrum);
        r->source[j].history=malloc(size);
        if(!r->source[j].history){room_dispose(r);return NULL;}
        memset(r->source[j].history,0,size);
    }
    return r;
}
void room_reset(Room*r){
    if(!r)return;
    // Invalidate the history ring without clearing several MB on the audio thread.
    for(int j=0;j<2;j++)r->source[j].head=r->source[j].used=0;
    r->i=0;
    r->bass=r->air=r->farLP=r->fast=r->slow=0;
    r->band[0]=r->band[1]=r->bandShape[0]=r->bandShape[1]=0;
    r->clean=r->body=0;
    memset(r->output,0,sizeof r->output);
    memset(r->tail,0,sizeof r->tail);
}
void room_dispose(Room*r){
    if(!r)return;
    free(r->source[0].history);free(r->source[1].history);
    if(r->plan)vDSP_destroy_fftsetup(r->plan);
    free(r);
}
static inline void sum_product(Transform*restrict t,const Spectrum*restrict x,const Spectrum*restrict h){
    for(int j=0;j<BINS;j++){
        t->re[j]+=x->re[j]*h->re[j]-x->im[j]*h->im[j];
        t->im[j]+=x->re[j]*h->im[j]+x->im[j]*h->re[j];
    }
}
static void process_block(Room*r){
    memset(r->sum,0,sizeof r->sum);
    for(int j=0;j<2;j++){
        const Zone*z=r->ir->z+j;
        Source*p=r->source+j;
        memset(&r->tmp,0,sizeof r->tmp);
        memcpy(r->tmp.re,p->send,sizeof p->send);
        forward(r->plan,&r->tmp,p->history+p->head);
        if(p->used<z->n)p->used++;
        int index=p->head;
        for(int k=0;k<p->used;k++){
            const Spectrum*x=p->history+index;
            sum_product(&r->sum[0],x,&z->kernel[k].side[0]);
            sum_product(&r->sum[1],x,&z->kernel[k].side[1]);
            if(--index<0)index=z->n-1;
        }
        if(++p->head==z->n)p->head=0;
    }
    for(int ch=0;ch<2;ch++){
        Transform*t=r->sum+ch;
        for(int k=1;k<HOP;k++){
            t->re[FFT_N-k]=t->re[k];t->im[FFT_N-k]=-t->im[k];
        }
        transform(r->plan,t,FFT_INVERSE);
        for(int k=0;k<HOP;k++){
            r->output[ch][k]=r->tail[ch][k]+t->re[k]*(1.f/FFT_N);
            r->tail[ch][k]=t->re[k+HOP]*(1.f/FFT_N);
        }
    }
}
void room_process(Room*r,float l,float b,float nearSend,float farSend,float*outL,float*outR){
    float mid=.5f*(l+b);
    r->bass+=.016f*(mid-r->bass);
    r->air+=.61f*(mid-r->bass-r->air);
    r->farLP+=.55f*(r->air-r->farLP);
    // A little more of each new attack reaches the rear of the space.
    // The contrast is bounded. The late return itself stays untouched.
    float v=fabsf(r->air);
    r->fast+=(v-r->fast)*(v>r->fast?.020f:.0012f);
    r->slow+=(v-r->slow)*.00013f;
    float transient=curve((r->fast-1.35f*r->slow)/(.055f+2.f*r->slow));
    int k=r->i;
    *outL=r->output[0][k];*outR=r->output[1][k];
    // Pull back broad ringing areas before they can smear into the return.
    // A pair of unity-peak band-pass filters only touches the far send.
    float far=r->farLP;
    const float centres[2]={.04976f,.15183f};
    const float invQ[2]={.57f,.64f};
    for(int j=0;j<2;j++){
        float low=r->band[j]+centres[j]*r->bandShape[j];
        float high=far-low-invQ[j]*r->bandShape[j];
        float band=r->bandShape[j]+centres[j]*high;
        far-=.38f*invQ[j]*band;
        r->band[j]=low;r->bandShape[j]=band;
    }
    // Round off brittle high-frequency slap in the early reflections.
    r->clean+=.41f*(r->air-r->clean);
    r->body+=.27f*(far-r->body);
    r->source[0].send[k]=r->clean*nearSend;
    r->source[1].send[k]=r->body*farSend*(1.035f+.35f*transient);
    if(++r->i==HOP){process_block(r);r->i=0;}
}
