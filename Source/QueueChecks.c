// Feed deterministic queue timestamps through the real presentation mapper.
// No audio device, microphone or run loop required.
#include <AudioToolbox/AudioToolbox.h>
#include <assert.h>
#include <stdio.h>
#include <string.h>

static double when, current;
static uint64_t hostStamp;
static int clockReady,failNext;
static OSStatus enqueue(AudioTimeStamp *out) {
    if(failNext){failNext=0;return -1;}
    out->mSampleTime=when;
    if(when>=0)out->mFlags=kAudioTimeStampSampleTimeValid;
    return noErr;
}
static OSStatus readClock(AudioTimeStamp *out) {
    out->mSampleTime=current;
    out->mFlags=kAudioTimeStampSampleTimeValid;
    if(hostStamp){out->mFlags|=kAudioTimeStampHostTimeValid;out->mHostTime=hostStamp;}
    return clockReady?noErr:-1;
}
#define AudioQueueEnqueueBufferWithParameters(q,b,n,p,a,z,k,v,t,r) enqueue(r)
#define AudioQueueGetCurrentTime(q,l,r,d) readClock(r)
#include "Output.c"

void sprout_run(DSP*d,int frames,float*l,float*r) {
    (void)d;
    memset(l,0,frames*sizeof(float));
    memset(r,0,frames*sizeof(float));
}
static void automatic_input(void){
    const double rates[4]={44100,48000,96000,192000};
    float pcm[1024],out[512];
    AudioBufferList buf={.mNumberBuffers=1,.mBuffers={{2,sizeof(pcm),pcm}}};
    for(int r=0;r<4;r++){
        InputCueBuffer*q=sprout_cue_new(rates[r],0);assert(q);
        for(int j=0;j<512;j++){pcm[j*2]=j%32<16?.012f:-.012f;pcm[j*2+1]=0;}
        assert(sprout_cue_pick(q,&buf,0,512,1)==0);
        assert(sprout_cue_pick(q,&buf,0,512,0)==0);
        pcm[1]=.9f; // before the recording boundary
        assert(sprout_cue_pick(q,&buf,1,511,0)==0);
        pcm[1]=0;
        pcm[2*23+1]=.06f; // used to fall between every fourth sample
        assert(sprout_cue_pick(q,&buf,1,511,0)==2);
        sprout_cue_level(q,100,100);
        sprout_cue_input(q,&buf,512);sprout_cue_output(q,out,512);
        for(int j=0;j<512;j++)assert(j==23?out[j]>0:out[j]==0);
        pcm[2*23+1]=0;
        assert(sprout_cue_pick(q,&buf,0,512,0)==2); // rest
        for(int j=0;j<512;j++){pcm[j*2]=.25f;pcm[j*2+1]=0;}
        assert(sprout_cue_pick(q,&buf,0,512,0)==1); // real new attack
        sprout_cue_reset_pick(q,0);
        for(int j=0;j<1024;j++)pcm[j]=0;
        assert(!sprout_cue_pick(q,&buf,0,512,0));
        sprout_cue_free(q);
    }
    puts("PASS: automatic mic routing at four rates, count-in, offset, single-sample strike, monitor follows take, no noise switch in rests, reset");
}
static void input_cue(void){
    assert(!sprout_cue_new(0,0));
    float src[512],dst[256];
    AudioBufferList list={.mNumberBuffers=1,.mBuffers={{2,sizeof(src),src}}};
    for(int i=0;i<256;i++){src[i*2]=.25f;src[i*2+1]=-.6f;}
    InputCueBuffer *q=sprout_cue_new(48000,0);
    assert(q);
    sprout_cue_input(q,&list,256);
    sprout_cue_output(q,dst,256);
    for(int i=0;i<256;i++)assert(dst[i]==0);
    // The same dry stereo buffer remains available unmodified to the tap.
    sprout_cue_level(q,50,80);
    for(int i=0;i<220;i++){
        sprout_cue_input(q,&list,256);
        sprout_cue_output(q,dst,256);
    }
    assert(fabsf(dst[255]+.24f)<.00001f && src[0]==.25f && src[1]==-.6f);
    sprout_cue_select(q,1);
    sprout_cue_input(q,&list,256);sprout_cue_output(q,dst,256);
    assert(fabsf(dst[255]-.1f)<.00001f);
    sprout_cue_level(q,100,100);
    sprout_cue_input(q,&list,256);sprout_cue_output(q,dst,256);
    assert(dst[0]>.1f && dst[0]<.11f && dst[255]>.23f);
    sprout_cue_input(q,&list,256);sprout_cue_level(q,0,100);sprout_cue_output(q,dst,256);
    for(int i=0;i<256;i++)assert(dst[i]==0);
    sprout_cue_level(q,100,100);sprout_cue_output(q,dst,256);
    for(int i=0;i<256;i++)assert(dst[i]==0);
    sprout_cue_select(q,2);
    AudioBufferList *planar=calloc(1,sizeof(AudioBufferList)+sizeof(AudioBuffer));
    planar->mNumberBuffers=2;
    planar->mBuffers[0]=(AudioBuffer){1,256*sizeof(float),src};
    planar->mBuffers[1]=(AudioBuffer){1,256*sizeof(float),src+256};
    src[257]=NAN;src[258]=INFINITY;src[511]=-.35f;
    sprout_cue_input(q,planar,256);sprout_cue_output(q,dst,256);
    assert(dst[1]==0 && dst[2]==0 && dst[255]<-.32f);
    sprout_cue_level(q,100,0);
    sprout_cue_input(q,planar,256);sprout_cue_output(q,dst,256);
    for(int i=0;i<256;i++)assert(dst[i]==0);
    free(planar);sprout_cue_free(q);
    float batch[4800];
    for(int j=0;j<4800;j++)batch[j]=.35f;
    AudioBufferList tap={.mNumberBuffers=1,.mBuffers={{1,sizeof(batch),batch}}};
    q=sprout_cue_new(48000,1);
    sprout_cue_level(q,100,100);
    sprout_cue_input(q,&tap,4800);
    for(int j=0;j<4800;j+=120){
        sprout_cue_output(q,dst,120);
        assert(dst[119]>.22f);
    }
    sprout_cue_free(q);
    puts("PASS: batched microphone fallback remains continuous across 40 small output callbacks");
    puts("PASS: dry mic cue, channel auto/lock, planar, interleaved, wrap, input isolation, master level, mute and stale-audio drain");
}
static void return_filter(void){
    // Synthetic, independent test channels, no actual device or session.
    enum { Samples=16384,N=2048 };
    static float l[Samples],r[Samples],src[2*N],out[N];
    unsigned seed=47819;
    for(unsigned i=1;i<Samples;i++){
        seed=seed*1664525u+1013904223u;
        l[i]=.80f*l[i-1]+.12f*((float)(seed>>8)/8388608.f-1);
        seed=seed*1664525u+1013904223u;
        r[i]=.76f*r[i-1]+.14f*((float)(seed>>8)/8388608.f-1);
    }
    // Exercise ring wrap before sampling the final few hundred ms.
    for(int k=0;k<3;k++)for(int i=0;i<Samples;i+=blockSize)cue_reference_block(l+i,r+i,blockSize);
    AudioBufferList buf={.mNumberBuffers=1,.mBuffers={{2,sizeof(src),src}}};
    for(unsigned i=0;i<4;i++){
        double rate=(double[]){44100,48000,96000,192000}[i];
        InputCueBuffer*q=sprout_cue_new(rate,0);assert(q);
        sprout_cue_level(q,100,100);
        for(int j=0;j<3;j++){
            sprout_cue_reset_pick(q,0);
            for(int k=0;k<N;k++){
                double d=8509+k*48000./rate;
                int p=(int)d;
                float x=l[p]+(l[p+1]-l[p])*(d-p);
                float y=r[p]+(r[p+1]-r[p])*(d-p);
                src[2*k]=j==0?x*.4f:j==1?-y*.7f:(x+y)*.5f;
                src[2*k+1]=0;
            }
            assert(!sprout_cue_pick(q,&buf,0,N,0));
            assert(sprout_cue_rejected(q));
            sprout_cue_input(q,&buf,N);sprout_cue_output(q,out,N);
            for(int k=0;k<N;k++)assert(out[k]==0);
            assert(!sprout_cue_peak(q) && !sprout_cue_channel(q));
            for(unsigned k=237;k<555;k++)src[2*k+1]=k%50<25?.018f:-.018f;
            assert(sprout_cue_pick(q,&buf,0,N,0)==2);
            assert(!sprout_cue_rejected(q));
            sprout_cue_input(q,&buf,N);sprout_cue_output(q,out,N);
            assert(sprout_cue_channel(q)==2 && sprout_cue_peak(q)==.018f && sprout_cue_peak(q)==0.f);
            // Previously viable input becomes a return. No stale selection.
            for(int k=0;k<N;k++){src[2*k+1]=src[2*k];src[2*k]=0;}
            assert(!sprout_cue_pick(q,&buf,0,N,0) && sprout_cue_rejected(q));
        }
        assert(sprout_cue_ticks(q)==6);
        sprout_cue_free(q);
    }
    // Monitor-only auto mode must work before a recording is armed.
    InputCueBuffer*q=sprout_cue_new(48000,0);
    sprout_cue_level(q,100,100);
    for(int i=0;i<N;i++){src[i*2]=l[8601+i];src[i*2+1]=0;}
    sprout_cue_input(q,&buf,N);sprout_cue_output(q,out,N);
    assert(!sprout_cue_channel(q) && sprout_cue_rejected(q) && !sprout_cue_peak(q));
    sprout_cue_select(q,1);
    sprout_cue_input(q,&buf,N);sprout_cue_output(q,out,N);
    assert(sprout_cue_channel(q)==1 && !sprout_cue_rejected(q) && sprout_cue_peak(q)>.025f);
    memset(src,0,sizeof(src));sprout_cue_input(q,&buf,N);
    assert(!sprout_cue_peak(q) && sprout_cue_ticks(q)==3);
    sprout_cue_free(q);
    // Learn a loopback during count-in. The first few frames at
    // the bar boundary alone would not be enough to identify it.
    q=sprout_cue_new(48000,0);
    for(int i=0;i<N;i++){src[i*2]=l[8601+i];src[i*2+1]=0;}
    assert(!sprout_cue_pick(q,&buf,0,N-12,1));
    assert(!sprout_cue_pick(q,&buf,N-12,12,0) && sprout_cue_rejected(q));
    memset(src,0,sizeof(src));
    for(int i=0;i<6;i++)sprout_cue_pick(q,&buf,0,N,0);
    src[14]=.8f;
    assert(sprout_cue_pick(q,&buf,0,N,0)==1);
    sprout_cue_free(q);
    q=sprout_cue_new(192000,0);
    sprout_cue_level(q,100,100);
    for(int j=0;j<3;j++){
        for(int i=0;i<64;i++){
            int at=8601+16*j+i/4;
            src[2*i]=l[at]+(l[at+1]-l[at])*(i%4)*.25f;
        }
        sprout_cue_input(q,&buf,64);
    }
    assert(!sprout_cue_channel(q) && sprout_cue_rejected(q));
    sprout_cue_free(q);
    cue_reference_reset();
    puts("PASS: held return across count-in, recovery after silence and 64-frame preview at 192 kHz");
    puts("PASS: return rejection at 44.1/48/96/192 kHz, L/R/mono, weaker live input, stale choice cleared, preview, manual override, peak and ticks");
}
int main(void) {
    return_filter();
    automatic_input();input_cue();
    Device q={.presented=-1,.completed=-1};
    q.q=(AudioQueueRef)&q;
    float bytes[2*blockSize];
    AudioQueueBuffer b={.mAudioData=bytes,.mAudioDataBytesCapacity=sizeof bytes};
    when=-1;
    for(int i=0;i<bufferCount;i++)assert(push(&q,&b)==noErr);
    assert(sprout_presented_frame(&q)==-1);
    clockReady=1;
    for(int i=-1;i<768;i++){
        current=i+.2;
        assert(sprout_presented_frame(&q)==i);
    }
    assert(!output_failed_at(&q,10));
    assert(!output_failed_at(&q,1500000009));
    assert(output_failed_at(&q,1500000010));
    when=1024;next(&q,q.q,&b);
    assert(!output_failed_at(&q,1600000000));
    assert(sprout_presented_host(&q)>0);
    hostStamp=941381;
    current=951;assert(sprout_presented_frame(&q)==767);
    assert(sprout_presented_host(&q)==0);
    current=1024;assert(sprout_presented_frame(&q)==768);
    assert(sprout_presented_host(&q)==hostStamp);
    current=1020;assert(sprout_presented_frame(&q)==768);
    assert(sprout_presented_host(&q)==0);
    assert(!sprout_probe_open(NULL,1));
    failNext=1;next(&q,q.q,&b);
    assert(q.lostBuffers==1 && !output_failed_at(&q,1700000000));
    when=1280;next(&q,q.q,&b);
    current=1280;assert(sprout_presented_frame(&q)==1280);
    for(int i=0;i<3*stampCount;i++){
        when+=blockSize;next(&q,q.q,&b);
        current=when-2*blockSize+17;
        if(i>=1)assert(sprout_presented_frame(&q)==(int64_t)current);
    }
    clockReady=0;
    when+=blockSize;next(&q,q.q,&b);
    // One missing enqueue leaves two blocks, so fallback must track
    // the buffer actually retired, not a constant three-buffer offset.
    assert(sprout_presented_frame(&q)==(int64_t)when-blockSize-1);
    failNext=1;next(&q,q.q,&b);
    assert(!output_failed_at(&q,5000000000ULL) && q.lostBuffers==2);
    when+=blockSize;next(&q,q.q,&b);
    assert(!output_failed_at(&q,5500000000ULL));
    failNext=1;next(&q,q.q,&b);
    assert(output_failed_at(&q,5500000010ULL));
    q.closing=1;
    int64_t retired=q.retired;
    next(&q,q.q,&b);
    assert(q.retired==retired && !sprout_output_failed(&q));
    puts("PASS: output stall, recovery, three intermittent buffer losses, shutdown guard");
    puts("PASS: AudioQueue priming, presentation, gap, failed enqueue, clock fallback and timestamp ring wrap");
}
