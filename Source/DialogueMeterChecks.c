// Public-API stereo probes. Compare the actual left-channel reply when the
// right-channel recording alone changes. No microphone or device is opened.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

enum { Step=3000, MaxSteps=128 };
enum { Gaps, Dynamics, Colour };
static float l[Step*MaxSteps],r[Step*MaxSteps];
typedef struct {int clip[MaxSteps];float response[MaxSteps];} Take;

static DSP *loop(int length,int call,int mode){
    DSP*d=sprout_new();assert(d);
    float pulse[Step],quiet[Step]={0};
    for(int i=0;i<length;i++){
        // Both recordings have identical anchors. For the last two
        // experiments all slots sound; swap only their level or frequency.
        float level=.30f;
        if(i%4){
            if(call)level=mode==Colour?.20f:i%4==call?.22f:mode==Dynamics?.06f:0;
            else level=mode==Gaps?.056f:mode==Colour?.20f:.07f+.037f*((i*7+3)%5);
        }
        // Fixed responder palette. Only the caller swaps the two
        // offbeats between 80 Hz and 3600 Hz at constant envelope.
        int bright=call?(mode==Colour && i%4==call):((0xceu>>(i%8))&1);
        float hz=bright?3600:80;
        for(int j=0;j<Step;j++){
            float w=sinf(3.14159265f*j/1800);
            pulse[j]=j<1800?level*w*w*cosf(6.2831853f*hz*j/48000):0;
        }
        assert(sprout_add(d,call?quiet:pulse,call?pulse:quiet,Step,48000,0));
    }
    sprout_set(d,0,2400);sprout_set(d,5,100);
    sprout_set(d,1,call || mode!=Gaps?100:50);
    sprout_set(d,2,call?0:mode==Gaps?55:96);
    sprout_set(d,3,call?0:100);
    sprout_set(d,12,length);sprout_set(d,31,length==14?14:16);
    if(length==14){sprout_source_unit(d,2);sprout_meter(d,(1<<24)|(7<<8)|21,0);}
    sprout_prepare(d);
    return d;
}
static Take perform(DSP*caller,DSP*reply,int trial,int mode,int n){
    DSP*a=trial%2?reply:caller,*b=trial%2?caller:reply;
    sprout_pair(a,b);
    sprout_set(reply,8,trial*17891);sprout_set(caller,8,111);
    sprout_reset(a);
    assert(n<=MaxSteps);
    for(int i=0;i<n*Step;i+=511)sprout_run(a,n*Step-i<511?n*Step-i:511,l+i,r+i);
    Take result={0};
    for(int i=0;i<n;i++){
        SproutCursor c;
        assert(sprout_cursor(reply,i*Step,&c));
        result.clip[i]=c.clip;
        float peak=0;int crossings=0;
        for(int j=i*Step+420;j<i*Step+1380;j++){
            peak=fmaxf(peak,fabsf(l[j]));
            crossings+=(l[j]>0)!=(l[j-1]>0);
        }
        assert((peak>.01f)==(c.clip>=0));
        if(mode!=Gaps)assert(c.clip>=0);
        if(mode==Colour)assert((crossings>18)==((0xceu>>(c.clip%8))&1));
        result.response[i]=mode==Gaps?peak>.01f:mode==Dynamics?peak:crossings>18;
    }
    sprout_pair(a,NULL);
    return result;
}
static void test(int source,int length,int mode){
    DSP*first=loop(source,1,mode),*last=loop(source,3,mode),*answer=loop(length,0,mode);
    // A 7/8 reply needs a third pass to hear a whole 4/4 call.
    int n=length*(length==14?3:2);
    double space=0,occupied=0;
    for(int trial=1;trial<=3;trial++){
        Take a=perform(first,answer,trial,mode,n),b=perform(last,answer,trial,mode,n);
        // A high-depth 4-bar take can now answer on bar two. The first
        // bar must be identical, and a change must arrive before its wrap.
        int opening=length==64?16:length;
        for(int i=0;i<opening;i++)assert(a.clip[i]==b.clip[i]);
        if(length==64){
            int changed=0;
            for(int i=opening;i<length;i++)changed+=a.clip[i]!=b.clip[i];
            assert(changed>0);
        }
        for(int i=length+1;i<n;i+=2){
            // Follow the CALLER's phase at the common sixteenth, not
            // scaled bar positions. Compare open/quiet/low with busy/loud/high.
            int early=(i%source)%4==1;
            space+=early?b.response[i]:a.response[i];
            occupied+=early?a.response[i]:b.response[i];
        }
    }
    printf("Call %d, reply %d: %s %.3f vs %.3f\n",source,length,
           mode==Gaps?"hits":mode==Dynamics?"peak sum":"bright attacks",space,occupied);
    assert(space>occupied);
    sprout_free(first);sprout_free(last);sprout_free(answer);
}
// Rotate the short call only after both parts have begun a new turn.
// It must not change the simultaneously scheduled bar or any earlier
// material, but the long reply can adapt before its next four-bar wrap.
static void live_call(void){
    DSP*caller=loop(16,1,Gaps),*reply=loop(64,0,Gaps);
    int prior[MaxSteps]={0};
    for(int swap=0;swap<=1;swap++){
        DSP*a=swap?reply:caller,*b=swap?caller:reply;
        sprout_pair(a,b);
        int reactions=0;
        for(int pass=0;pass<=1;pass++){
            sprout_set_origin(caller,0,0);
            sprout_set(caller,8,247);sprout_set(reply,8,431);sprout_reset(a);
            for(int i=0;i<MaxSteps;i++){
                if(pass && i==64)sprout_set_origin(caller,2,1);
                sprout_run(a,Step,l,r);
                int clip=sprout_get(reply,10);
                if(!pass)prior[i]=clip;
                else if(i<80)assert(clip==prior[i]);
                else if(i<96)reactions+=clip!=prior[i];
            }
        }
        assert(reactions>0);
        sprout_pair(a,NULL);
    }
    sprout_free(caller);sprout_free(reply);
    puts("PASS: a changed call in bar 5 reaches bar 6, both directions, no early change");
}
int main(void){
    setbuf(stdout,NULL);
    live_call();
    test(16,64,Gaps);test(16,14,Gaps);
    test(14,16,Dynamics);test(64,16,Colour);
    puts("PASS: unequal loops and 7/8 against 4/4, gaps and full-density level and timbre responses");
}
