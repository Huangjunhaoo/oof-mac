// One input callback writes mono at the device rate. The cue source pulls
// at that same rate. AVAudioMixerNode converts to the output device rate.
// This path is deliberately outside the transport, effects and file writer.
// Last successfully queued master frames. Never include headphone monitoring
// or failed enqueues. OOF runs one master AudioQueue. Close joins its writer;
// input and preview may concurrently inspect the same short history.
enum { CueHistory=32768, CueIndexMask=CueHistory-1, CueBucket=32, CueBuckets=CueHistory/CueBucket };
static struct {
    _Atomic float pcm[3][CueHistory];
    _Atomic unsigned anchors[3][CueBuckets];
    _Atomic uint64_t end;
} cueReference;

static void cue_reference_reset(void){
    atomic_store_explicit(&cueReference.end,0,memory_order_release);
}
static void cue_reference_block(const float*l,const float*r,unsigned frames){
    // The output block is an integer number of buckets. Store the strongest
    // sample in each: candidate alignment works at 48 kHz resolution without
    // scanning every lag or allocating an FFT on the callback.
    uint64_t start=atomic_load_explicit(&cueReference.end,memory_order_relaxed);
    for(unsigned i=0;i+CueBucket<=frames;i+=CueBucket){
        unsigned slot=(unsigned)(start+i)&CueIndexMask;
        float peak[3]={0};unsigned anchor[3]={0};
        for(unsigned j=0;j<CueBucket;j++){
            float a=l[i+j],b=r[i+j],v[3]={a,b,.5f*(a+b)};
            for(int k=0;k<3;k++){
                atomic_store_explicit(&cueReference.pcm[k][slot+j],v[k],memory_order_relaxed);
                if(fabsf(v[k])>peak[k]){peak[k]=fabsf(v[k]);anchor[k]=j+1;}
            }
        }
        for(int k=0;k<3;k++)
            atomic_store_explicit(&cueReference.anchors[k][slot/CueBucket],peak[k]>.00001f?anchor[k]:0,memory_order_relaxed);
    }
    atomic_store_explicit(&cueReference.end,start+frames,memory_order_release);
}
static inline float cue_ref(unsigned k,unsigned pos){
    return atomic_load_explicit(&cueReference.pcm[k][pos&CueIndexMask],memory_order_relaxed);
}

// Compare a region around the strongest input event to L, R and mono.
// First find a likely offset using 16 probes. Then verify the waveform
// independently and at higher resolution. Correlation ignores gain/polarity.
static int cue_is_return(const float*x,unsigned step,unsigned frames,unsigned peakAt,double ratio){
    uint64_t end=atomic_load_explicit(&cueReference.end,memory_order_acquire);
    if(end<64 || frames<32 || frames*ratio<32)return 0;
    unsigned span=(unsigned)fmin(frames,1152./ratio);
    unsigned from=peakAt>span/2?peakAt-span/2:0;
    if(from>frames-span)from=frames-span;
    unsigned left=(unsigned)lround((peakAt-from)*ratio);
    unsigned right=(unsigned)lround((from+span-1-peakAt)*ratio);
    unsigned limit=(unsigned)fmin(end,12288.+frames*ratio);
    if(limit>CueHistory-2048)limit=CueHistory-2048;
    int offset[16];float value[16],energy=0;
    for(unsigned i=0;i<16;i++){
        unsigned j=from+((i*2+1)*span)/32;
        offset[i]=(int)lround(((double)j-peakAt)*ratio);
        // Probe as close as possible to a reference sample at high rates.
        int at=(int)peakAt+(int)lround(offset[i]/ratio);
        if(at>=0 && (unsigned)at<frames)j=(unsigned)at;
        float a=x[j*step];
        value[i]=isfinite(a)?a:0;energy+=value[i]*value[i];
    }
    if(energy<1.e-9f)return 0; // A single click isn't enough evidence.
    float best=.58f;unsigned match=0,source=0;
    for(unsigned k=0;k<3;k++){
        for(unsigned age=CueBucket;age<=limit;age+=CueBucket){
            unsigned pos=((unsigned)end-age)&CueIndexMask;
            unsigned point=atomic_load_explicit(&cueReference.anchors[k][pos/CueBucket],memory_order_relaxed);
            if(!point)continue;
            unsigned lag=age-point+1;
            if(lag+left>limit || lag<=right)continue;
            pos+=point-1;
            float dot=0,power=0;
            for(unsigned i=0;i<16;i++){
                float b=cue_ref(k,pos+offset[i]);
                dot+=b*value[i];power+=b*b;
            }
            if(power>1.e-10f && dot*dot>best*power*energy){
                best=dot*dot/(power*energy);match=pos;source=k;
                if(best>.9998f)goto verify;
            }
        }
    }
    if(best<=.58f)return 0;
verify:;
    unsigned hop=span/192+1;
    for(int phase=0;phase<5;phase++){
        // Adjacent phase checks tolerate half-frame conversion offsets.
        float delta=(float[]){0.f,-.5f,.5f,-1.f,1.f}[phase];
        float sx=0,sy=0,xx=0,yy=0,xy=0;
        unsigned count=0;
        for(unsigned j=from;j<from+span;j+=hop){
            float a=x[j*step];if(!isfinite(a))continue;
            double exact=((double)j-peakAt)*ratio+delta;
            int d=(int)floor(exact);
            float t=(float)(exact-d),b=cue_ref(source,match+d);
            b+=t*(cue_ref(source,match+d+1)-b);
            sx+=a;sy+=b;xx+=a*a;yy+=b*b;xy+=a*b;count++;
        }
        if(count<24 || xx<1.e-8f || yy<1.e-9f)continue;
        float vx=xx-sx*sx/count,vy=yy-sy*sy/count,cov=xy-sx*sy/count;
        float threshold=span*ratio<96?.95f:span*ratio<200?.90f:.79f;
        if(vx>.02f*xx && vy>.02f*yy && cov*cov>threshold*vx*vy && xy*xy>.66f*xx*yy)return 1;
    }
    return 0;
}

enum { CueSize=32768, CueMask=CueSize-1, CueInputs=256 };
typedef struct {
    unsigned selected,measured,warmed,rejected;
    double ratio;
    float floor[CueInputs];
    unsigned returnHold[CueInputs];
} CueSelector;
struct InputCueBuffer {
    _Atomic unsigned head,tail,channel,level;
    _Atomic unsigned manual,heard,ticks,recordRejected,previewRejected;
    _Atomic float peak,inputGain;
    _Atomic unsigned batch;
    unsigned window,primed,partial,partialChannels,minFrame;
    float *shortInput;
    CueSelector preview,record;
    float levelSmooth,coefficient,inputSmooth;
    float pcm[CueSize];
};
InputCueBuffer *sprout_cue_new(double rate,int channel){
    if(!isfinite(rate)||rate<8000||rate>384000||channel<0||channel>32)return NULL;
    InputCueBuffer *q=calloc(1,sizeof(*q));
    if(q){
        q->coefficient=1.f-expf(-1.f/(float)(rate*.002));
        q->channel=channel;q->manual=channel;
        q->inputGain=q->inputSmooth=1.f;
        q->record.ratio=q->preview.ratio=48000./rate;
        q->window=(unsigned)lround(rate*.005);
        q->minFrame=(unsigned)ceil(rate*.001);
        if(!channel){
            q->shortInput=calloc(2*q->minFrame*CueInputs,sizeof(float));
            if(!q->shortInput){free(q);return NULL;}
        }
    }
    return q;
}
void sprout_cue_free(InputCueBuffer*q){if(q)free(q->shortInput);free(q);}
// Same fixed input trim as the recording tap. The cue taps dry device
// frames, so it needs its own copy of the setting, never a second stage.
void sprout_cue_gain(InputCueBuffer*q,int db){
    if(q)q->inputGain=(db>=0 && db<=24 && db%6==0)?powf(10.f,db*.05f):1.f;
}
void sprout_cue_level(InputCueBuffer*q,int percent,int master){
    if(!q)return;
    unsigned a=percent<0?0:percent>100?100:percent;
    unsigned b=master<0?0:master>100?100:master;
    q->level=a*b;
}
// Manual choices always bypass automatic selection.
void sprout_cue_select(InputCueBuffer*q,int channel){
    if(q && channel>=0){
        q->channel=(unsigned)channel;q->manual=(unsigned)channel;
        q->recordRejected=0;q->previewRejected=0;
    }
}
static const float* cue_plane(const AudioBufferList*list,unsigned channel,unsigned frames,unsigned*stride){
    int interleaved=list->mNumberBuffers==1;
    if(!interleaved && channel>=list->mNumberBuffers)return NULL;
    const AudioBuffer*b=&list->mBuffers[interleaved?0:channel];
    *stride=b->mNumberChannels;
    if(!b->mData || (interleaved && channel>=*stride) || !*stride ||
       b->mDataByteSize/sizeof(float)/ *stride<frames)return NULL;
    return (const float*)b->mData+(interleaved?channel:0);
}
// Each recording tap and the count-in monitor use the same measurements.
// Keep their state separate: they can run on different audio threads, and
// the monitor must never lock the take to something heard before beat one.
static unsigned cue_pick(CueSelector*s,const AudioBufferList*list,unsigned offset,unsigned frames,unsigned window,int warming){
    if(!list||!list->mNumberBuffers||!frames||offset>UINT32_MAX-frames)return 0;
    unsigned n=list->mNumberBuffers==1?list->mBuffers[0].mNumberChannels:list->mNumberBuffers;
    unsigned best=0,prior=s->selected<=n?s->selected:0;
    float top=0,priorScore=0;
    unsigned blocked=0;
    for(unsigned c=0;c<n;c++){
        unsigned step=1;
        const float*x=cue_plane(list,c,offset+frames,&step);
        if(!x)continue;
        x+=(size_t)offset*step;
        // Five-ms windows reveal short hits in a long, otherwise quiet
        // callback. Read every frame, including odd-index snare transients.
        float peak=0,total=0,high=0,low=INFINITY;unsigned peakAt=0;
        for(unsigned j=0;j<frames;){
            unsigned len=frames-j<window?frames-j:window;
            float power=0;
            for(unsigned k=0;k<len;k++){
                float a=x[(size_t)(j+k)*step];
                if(!isfinite(a))continue;
                float v=fminf(1.f,fabsf(a));
                power+=v*v;if(v>peak){peak=v;peakAt=j+k;}
            }
            total+=power;
            float local=power/(float)(frames<window?frames:window);
            high=fmaxf(high,local);
            if(len==window || frames<window)low=fminf(low,local);
            j+=len;
        }
        float mean=total/frames;
        float bed=c<CueInputs && s->measured?s->floor[c]:0.f;
        float power=fmaxf(mean,fmaxf(high*.5f,peak*peak*.012f));
        // Learn the quiet part of the count-in, not its loudest stroke.
        // For an immediate start also learn steady spill between attacks.
        if(c<CueInputs){
            float observed=fminf(mean,low);
            if(!s->measured)s->floor[c]=observed;
            else{
                // A sustained note on the performing channel must not
                // become the noise floor halfway through a long phrase.
                float speed=observed<bed?.76f:(warming?.18f:c+1==prior?0.f:.025f);
                s->floor[c]=bed+speed*(observed-bed);
            }
        }
        // Remember matches across a quiet tail, a very short block or
        // a split downbeat. Learn returns during count-in, before arming.
        unsigned held=c<CueInputs?s->returnHold[c]:0;
        if(c<CueInputs)s->returnHold[c]=held>frames?held-frames:0;
        if(power<.000002f)continue;
        if(warming || held){
            if(c<CueInputs && cue_is_return(x,step,frames,peakAt,s->ratio))
                s->returnHold[c]=window*36;
            if(held){blocked=1;if(c+1==prior)prior=0;}
            continue;
        }
        // A new, quieter attack can beat an already-present loud input.
        // Keep the current channel for similar signals and natural tails.
        float score=power;
        if(bed>0){
            float contrast=power/(bed+.0000003f);
            if(contrast<2.25f){
                // No new attack: a constant feed must not take over
                // between two notes. Keep the tail of the chosen input.
                if(prior && c+1!=prior)continue;
                if(!prior && s->warmed && n>1 && power<.0009f)continue;
                score=fminf(.0000005f,score*.0001f);
            }
            else score/=1.f+bed*4000.f;
        }
        if((c+1==prior || score>top) && cue_is_return(x,step,frames,peakAt,s->ratio)){
            if(c<CueInputs)s->returnHold[c]=window*36;
            blocked=1;
            if(c+1==prior)prior=0;
            continue;
        }
        if(c+1==prior)priorScore=score;
        if(score>top){top=score;best=c+1;}
    }
    s->measured=1;
    if(warming){s->warmed=1;return 0;}
    if(prior && (best==0 || priorScore*2.5f>=top))best=prior;
    if(blocked && top==0)best=0;
    s->rejected=blocked && !best;
    s->selected=best;
    return best;
}

void sprout_cue_reset_pick(InputCueBuffer*q,int channel){
    if(!q)return;
    q->record=(CueSelector){.ratio=q->record.ratio};
    sprout_cue_select(q,channel);
}

int sprout_cue_pick(InputCueBuffer*q,const void*buffers,unsigned offset,unsigned frames,int warming){
    if(!q)return 0;
    unsigned fixed=q->manual;
    if(fixed){
        unsigned step=1;
        return !warming && buffers && frames && offset<=UINT32_MAX-frames &&
               cue_plane(buffers,fixed-1,offset+frames,&step)?(int)fixed:0;
    }
    unsigned use=cue_pick(&q->record,buffers,offset,frames,q->window,warming);
    if(!warming){q->recordRejected=q->record.rejected;q->channel=use;}
    return (int)use;
}

int sprout_cue_rejected(InputCueBuffer*q){return q && !q->channel && (q->recordRejected || q->previewRejected);}
int sprout_cue_channel(InputCueBuffer*q){return q?(int)q->heard:0;}
unsigned sprout_cue_ticks(InputCueBuffer*q){return q?q->ticks:0;}
float sprout_cue_peak(InputCueBuffer*q){return q?atomic_exchange(&q->peak,0.f):0;}
void sprout_cue_input(InputCueBuffer*q,const void*buffers,unsigned frames){
    const AudioBufferList*list=buffers;
    if(!q)return;
    atomic_fetch_add_explicit(&q->ticks,1,memory_order_relaxed);
    if(!list||!list->mNumberBuffers||!frames||frames>CueSize/2){q->heard=0;return;}
    unsigned stride=1,use=q->channel;
    // A 32/64-frame quantum at high rates can be too short for a
    // correlation measurement. Combine up to two ms for automatic
    // preview only. The recording tap and manual route stay unbuffered.
    AudioBufferList joined;
    unsigned channels=list->mNumberBuffers==1?list->mBuffers[0].mNumberChannels:list->mNumberBuffers;
    if(!use && q->shortInput && frames<q->minFrame && channels && channels<=CueInputs){
        if(channels!=q->partialChannels){q->partialChannels=channels;q->partial=0;}
        for(unsigned c=0;c<channels;c++){
            unsigned step=1;
            const float*p=cue_plane(list,c,frames,&step);
            for(unsigned i=0;i<frames;i++)q->shortInput[(q->partial+i)*channels+c]=p?p[i*step]:0;
        }
        q->partial+=frames;
        if(q->partial<q->minFrame)return;
        frames=q->partial;
        joined.mNumberBuffers=1;
        joined.mBuffers[0]=(AudioBuffer){channels,(UInt32)(frames*channels*sizeof(float)),q->shortInput};
        list=&joined;
    }
    q->partial=0;
    if(!use){
        use=cue_pick(&q->preview,list,0,frames,q->window,0);
        q->previewRejected=q->preview.rejected;
        if(q->recordRejected)use=0;
    }else q->previewRejected=0;
    const float*x=use?cue_plane(list,use-1,frames,&stride):NULL;
    unsigned head=q->head,ready=head-q->tail;
    int write=q->level && ready<=CueSize-frames;
    float peak=0,target=q->inputGain,g=q->inputSmooth;
    if(!write || !head)g=target;
    for(unsigned i=0;i<frames;i++){
        float v=x?x[i*stride]:0;
        if(!isfinite(v))v=0;
        peak=fmaxf(peak,fabsf(v));
        // Ramp a manual change on a live monitor. Take gain is fixed
        // before recording starts and cannot change during the take.
        if(g!=target){
            g+=q->coefficient*(target-g);
            if(fabsf(target-g)<.0001f)g=target;
        }
        if(write)q->pcm[(head+i)&CueMask]=fminf(1.f,fmaxf(-1.f,v*g));
    }
    q->inputSmooth=g;
    peak=fminf(1.f,peak*target);
    q->heard=x?use:0;
    if(peak>q->peak)q->peak=peak;
    if(write){q->batch=frames;q->head=head+frames;}
}
void sprout_cue_output(InputCueBuffer*q,float*out,unsigned frames){
    if(!q||!out||!frames)return;
    unsigned h=q->head,t=q->tail,ready=h-t;
    float target=(float)q->level*.0001f;
    // Do not replay queued mic audio after a mute, stall or device change.
    if(!target){
        q->tail=h;q->primed=0;q->levelSmooth=0;
        memset(out,0,frames*sizeof(float));return;
    }
    if(!q->primed && ready<frames){
        memset(out,0,frames*sizeof(float));return;
    }
    // A fallback tap can deliver 4800 frames at once while the
    // output asks for 128. Keep a full fresh batch on that route.
    if(ready>4*frames+2048 && ready>q->batch+2*frames){
        ready=frames*2;t=h-ready;q->levelSmooth=0;
    }
    unsigned n=ready<frames?ready:frames;
    float g=q->levelSmooth;
    for(unsigned i=0;i<n;i++){
        g+=q->coefficient*(target-g);
        out[i]=q->pcm[(t+i)&CueMask]*g;
    }
    if(n<frames)memset(out+n,0,(frames-n)*sizeof(float));
    q->primed=n==frames;
    q->levelSmooth=q->primed?g:0;
    q->tail=t+n;
}
