#include "Sprout.h"
#include <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <time.h>
#include <mach/mach_time.h>
#include <string.h>
#include "InputCue.h"

enum { blockSize=256, bufferCount=3, stampCount=512 };
struct Device {
    DSP *d;
    float *probe;
    int probeFrames;
    AudioQueueRef q;
    // Each successful enqueue publishes a mapping from queue time to
    // renderer frames. Only the output callback writes after priming.
    _Atomic int64_t start[stampCount], source[stampCount], blocks;
    _Atomic int64_t completed;
    _Atomic int closing,lostBuffers;
    int64_t nextStart,rendered,retired;
    // Only the main thread reads or writes the presentation watchdog.
    int64_t presented,observedBlocks;
    uint64_t lastProgress,presentedHost;
};
static int sample_time(const AudioTimeStamp *time){
    return (time->mFlags&kAudioTimeStampSampleTimeValid) &&
           isfinite(time->mSampleTime) && fabs(time->mSampleTime)<0x1p53;
}
static OSStatus push(Device*t, AudioQueueBufferRef b){
    float l[blockSize],r[blockSize],*out=(float*)b->mAudioData;
    int64_t base=t->rendered;
    if(t->probe){
        for(int i=0;i<blockSize;i++)l[i]=r[i]=base+i<t->probeFrames?t->probe[base+i]:0.f;
    }else sprout_run(t->d,blockSize,l,r);
    t->rendered+=blockSize;
    for(int i=0;i<blockSize;i++){out[2*i]=l[i];out[2*i+1]=r[i];}
    b->mAudioDataByteSize=8*blockSize;
    AudioTimeStamp when={0};
    // NULL inStartTime keeps the usual gapless scheduling. If an underrun
    // inserts silence the reported start of the next buffer can move.
    OSStatus status=AudioQueueEnqueueBufferWithParameters(t->q,b,0,NULL,0,0,0,NULL,NULL,&when);
    if(status==noErr){
        if(!t->probe)cue_reference_block(l,r,blockSize);
        int64_t n=t->blocks,at=t->nextStart;
        // Some devices do not supply valid timestamps while priming.
        if(sample_time(&when) && when.mSampleTime>0)at=llround(when.mSampleTime);
        t->nextStart=at+blockSize;
        t->start[n%stampCount]=at;
        t->source[n%stampCount]=base;
        t->blocks=n+1;
    }
    return status;
}
static void next(void*ctx,AudioQueueRef q,AudioQueueBufferRef b){
    Device*t=ctx;
    if(t->closing || t->q!=q)return;
    // The callback returns a played buffer, even if this enqueue fails.
    // A lost buffer reduces the number in flight. Counting successful
    // pushes minus three would then keep the fallback clock a block late.
    t->completed=t->source[t->retired++ % stampCount]+blockSize-1;
    // A failed enqueue permanently retires this buffer. The remaining
    // buffers can still play, even across several intermittent failures.
    if(push(t,b)!=noErr)++t->lostBuffers;
}

// A disconnected device can also stop calling back without an enqueue
// error. Measure successful queue progress, independent of timestamp
// availability. A busy UI thread sees the progress on the next poll.
static int output_failed_at(Device*t,uint64_t now){
    if(!t || !t->q || t->closing)return 0;
    if(t->lostBuffers>=bufferCount)return 1;
    int64_t blocks=t->blocks;
    if(blocks!=t->observedBlocks){
        t->observedBlocks=blocks;
        t->lastProgress=now;
        return 0;
    }
    return now>=t->lastProgress && now-t->lastProgress>=UINT64_C(1500000000);
}
int sprout_output_failed(Device*t){
    return output_failed_at(t,clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
}

// Poll only from the UI thread while the device is owned by the player.
// AudioQueue time is relative to playback in the queue's input format
// (48 kHz), even when Core Audio converts to another hardware rate.
int64_t sprout_presented_frame(Device*t){
    if(!t || !t->q)return -1;
    AudioTimeStamp now={0};
    uint64_t before=mach_absolute_time();
    int valid=AudioQueueGetCurrentTime(t->q,NULL,&now,NULL)==noErr && sample_time(&now);
    uint64_t after=mach_absolute_time();
    t->presentedHost=0;
    int64_t blocks=t->blocks,frame=t->presented;
    if(valid){
        int64_t current=(int64_t)floor(now.mSampleTime);
        // Search newest first. Ignore the oldest entry, which the next
        // callback can reuse. In a gap hold the preceding buffer's end.
        for(int64_t i=blocks-1;i>=0 && blocks-i<stampCount;i--){
            int64_t at=t->start[i%stampCount];
            if(current<at)continue;
            int64_t delta=current-at;
            frame=t->source[i%stampCount]+(delta<blockSize?delta:blockSize-1);
            // The UI may spend several ms updating other tracks before
            // arming the gate. Pair the sample and host clocks here.
            if(delta<blockSize && frame>=t->presented){
                t->presentedHost=(now.mFlags&kAudioTimeStampHostTimeValid) && now.mHostTime
                    ? now.mHostTime:before+(after-before)/2;
            }
            break;
        }
    }else{
        // Priming a queue never lights a beat. Keep a monotonic floor when
        // a temporarily missing timestamp becomes available again.
        frame=t->completed;
    }
    if(frame>t->presented)t->presented=frame;
    return t->presented;
}
uint64_t sprout_presented_host(Device*t){return t?t->presentedHost:0;}
void sprout_close(Device*t){
    if(!t)return;
    t->closing=1;
    if(t->q){AudioQueueStop(t->q,true);AudioQueueDispose(t->q,true);}
    cue_reference_reset();
    free(t->probe);
    free(t);
}
static Device *open_output(DSP*d,const float*signal,int frames){
    AudioStreamBasicDescription f={48000,kAudioFormatLinearPCM,kAudioFormatFlagIsFloat|kAudioFormatFlagIsPacked,8,1,8,2,32,0};
    Device*t=calloc(1,sizeof(Device));if(!t)return NULL;
    if(signal){
        t->probe=malloc(sizeof(float)*frames);
        if(!t->probe){free(t);return NULL;}
        t->probeFrames=frames;
        for(int i=0;i<frames;i++)
            t->probe[i]=isfinite(signal[i])?fminf(.06f,fmaxf(-.06f,signal[i])):0.f;
    }
    cue_reference_reset();
    t->d=d;t->presented=t->completed=-1;
    if(AudioQueueNewOutput(&f,next,t,NULL,NULL,0,&t->q))goto fail;
    for(int i=0;i<bufferCount;i++){
        AudioQueueBufferRef b;
        if(AudioQueueAllocateBuffer(t->q,8*blockSize,&b)||push(t,b))goto fail;
    }
    if(AudioQueueStart(t->q,NULL))goto fail;
    t->observedBlocks=bufferCount;
    t->lastProgress=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    return t;
fail:
    sprout_close(t);return NULL;
}
Device *sprout_open(DSP*d){return d?open_output(d,NULL,0):NULL;}
Device *sprout_probe_open(const float *mono,int frames){
    if(!mono || frames<=0 || frames>48000*3)return NULL;
    return open_output(NULL,mono,frames);
}
