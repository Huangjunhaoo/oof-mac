// Offline only. Constant pulses expose the sign, position and release of each
// timed layer. Distinct syllable counts identify each material pass.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { N=1536, Step=3000, Bar=16*Step };
static float plus[N],minus[N],quiet[N],reference[Bar],left[Bar],right[Bar];

static int clips(DSP*d){
    return sprout_material_count(d,0)+sprout_material_count(d,1)+sprout_material_count(d,2);
}
static void state(DSP*d,int main,int detail,int last,int restore){
    assert(sprout_dub_mask(d,0)==main && sprout_dub_mask(d,1)==detail);
    assert(sprout_dub_group_layers(d,0)==__builtin_popcount(main));
    assert(sprout_dub_group_layers(d,1)==__builtin_popcount(detail));
    assert(sprout_dub_layers(d)==__builtin_popcount(main|(detail<<4)));
    assert(sprout_dub_last_slot(d)==(last<0?-1:last%4));
    assert(sprout_dub_last_group(d)==(last<0?-1:last/4));
    assert(sprout_dub_can_restore(d)==restore);
}
static void materials(void){
    DSP*d=sprout_new();assert(d);
    state(d,0,0,-1,0);
    assert(!sprout_dub_begin(d,0,0,0) && !sprout_dub_begin(d,1,0,4));
    assert(!sprout_dub_begin(d,1,-1,0) && !sprout_dub_begin(d,1,2,0));
    int mask[2]={0},total=0,last=-1;
    const int order[]={7,1,4,2,6,0,5,3};
    for(int i=0;i<8;i++){
        int p=order[i],g=p/4,s=p%4;
        unsigned id=10+i;
        assert(sprout_dub_begin(d,id,g,s));
        assert(!sprout_dub_begin(d,id+1,g,s));
        assert(!sprout_dub_finish(d,id+1,1));
        assert(!sprout_material(d,plus,N,48000,id+1));
        for(int k=0;k<=p;k++){
            sprout_dub_target(d,1-g);
            assert(sprout_material(d,plus,N,48000,id));
        }
        state(d,mask[0],mask[1],last,0);
        assert(clips(d)==total && sprout_dub_finish(d,id,1));
        assert(!sprout_dub_finish(d,id,1) && !sprout_dub_begin(d,id,g,s));
        mask[g]|=1<<s;last=p;total+=p+1;
        state(d,mask[0],mask[1],last,0);
        assert(clips(d)==total);
    }
    assert(!sprout_material(d,plus,N,48000,92));
    for(int p=0;p<8;p++){
        unsigned id=100+p*4;
        assert(sprout_dub_begin(d,id,p/4,p%4));
        for(int k=0;k<24;k++)assert(sprout_material(d,minus,N,48000,id));
        assert(!sprout_material(d,minus,N,48000,id));
        assert(clips(d)==total && sprout_dub_finish(d,id,1));
        state(d,15,15,p,1);
        assert(clips(d)==total-p-1+24);
        // Both a silent take and a cancelled valid take leave the preceding
        // undo available, even while replacing the same physical position.
        assert(sprout_dub_begin(d,id+1,p/4,p%4));
        assert(!sprout_material(d,quiet,N,48000,id+1));
        assert(!sprout_material(d,plus,N,NAN,id+1));
        assert(!sprout_dub_finish(d,id+1,1));
        assert(sprout_dub_begin(d,id+2,p/4,p%4));
        assert(sprout_material(d,plus,N,48000,id+2));
        assert(!sprout_dub_finish(d,id+2,0));
        state(d,15,15,p,1);
        assert(clips(d)==total-p-1+24);
        sprout_dub_undo(d);
        state(d,15,15,last,0);
        assert(clips(d)==total);
    }
    sprout_dub_undo(d);
    state(d,7,15,5,0);
    assert(clips(d)==total-4);
    assert(sprout_dub_begin(d,502,1,3) && sprout_material(d,plus,N,48000,502));
    sprout_dub_clear(d);
    assert(!sprout_dub_finish(d,502,1) && clips(d)==0);
    state(d,0,0,-1,0);

    // Default adds use the first hole, then spill. An add after a
    // replacement does not erase its independent backup.
    assert(sprout_dub_begin(d,503,0,3) && sprout_material(d,minus,N,48000,503));
    assert(sprout_dub_finish(d,503,1));
    sprout_dub_target(d,0);
    for(int k=0;k<3;k++){
        assert(sprout_material(d,plus,N,48000,504+k));
        state(d,8|((2<<k)-1),0,k,0);
    }
    assert(sprout_dub_begin(d,507,0,2) && sprout_material(d,minus,N,48000,507));
    assert(sprout_dub_finish(d,507,1));
    state(d,15,0,2,1);
    assert(sprout_material(d,plus,N,48000,508));
    state(d,15,1,4,0);
    sprout_dub_undo(d);
    state(d,15,0,2,1);
    assert(sprout_dub_undo_slot(d,0,2)==2);
    state(d,15,0,2,0);
    sprout_free(d);
}
static DSP*source(const float*pcm){
    DSP*d=sprout_new();assert(d);
    for(int i=0;i<16;i++)assert(sprout_add(d,pcm,pcm,N,48000,0));
    sprout_set(d,0,2400);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);
    return d;
}
static void render(DSP*d,int length){
    for(int i=0;i<length;i+=251){
        int n=length-i<251?length-i:251;
        sprout_run(d,n,left+i,right+i);
    }
    for(int i=0;i<length;i++)assert(isfinite(left[i]) && left[i]==right[i]);
}
static void audible(void){
    DSP*d=source(plus);
    sprout_material_mix(d,100,0);
    assert(sprout_material(d,plus,N,48000,1));
    sprout_reset(d);render(d,Bar);
    assert(sprout_material_hits(d)>0);
    memcpy(reference,left,sizeof left);
    assert(sprout_dub_begin(d,2,0,0));
    for(int i=0;i<8;i++)assert(sprout_material(d,minus,N,48000,2));
    sprout_reset(d);render(d,Bar);assert(!memcmp(reference,left,sizeof left));
    assert(sprout_dub_finish(d,2,1));
    sprout_reset(d);render(d,Bar);assert(memcmp(reference,left,sizeof left));
    sprout_dub_undo(d);
    sprout_reset(d);render(d,Bar);assert(!memcmp(reference,left,sizeof left));
    // A timed replacement must turn off the timbre trigger until undo.
    assert(sprout_dub_begin(d,3,0,0) && sprout_dub_file(d,5,16,minus,N,3,50));
    assert(sprout_dub_finish(d,3,1));
    sprout_reset(d);render(d,Bar);assert(!sprout_material_hits(d) && !clips(d));
    sprout_dub_undo(d);
    sprout_reset(d);render(d,Bar);assert(!memcmp(reference,left,sizeof left));
    sprout_free(d);
}
static void timed(void){
    DSP*d=source(quiet);
    for(int i=0;i<8;i++){
        int p=(i%2)*4+i/2;
        sprout_dub_target(d,p/4);
        assert(sprout_dub_file(d,2*p,16,plus,N,i+1,35+5*p));
    }
    state(d,15,15,7,0);
    sprout_reset(d);render(d,Bar);memcpy(reference,left,sizeof left);
    for(int i=0;i<8;i++)assert(reference[2*i*Step+300]>.01f);
    assert(sprout_dub_begin(d,9,1,2));
    assert(!sprout_dub_file(d,13,16,quiet,N,9,80));
    assert(!sprout_dub_finish(d,9,1));
    assert(sprout_dub_begin(d,10,1,2));
    assert(sprout_dub_file(d,13,16,minus,N,10,80));
    assert(!sprout_dub_file(d,13,16,plus,N,10,80));
    sprout_reset(d);render(d,Bar);assert(!memcmp(reference,left,sizeof left));
    assert(sprout_dub_finish(d,10,1));
    state(d,15,15,6,1);
    sprout_reset(d);render(d,Bar);
    assert(left[12*Step+300]==0 && left[13*Step+300]<-.01f);
    assert(!memcmp(reference,left,12*Step*sizeof(float)));
    assert(!memcmp(reference+14*Step,left+14*Step,2*Step*sizeof(float)));
    DSP*to=source(quiet);
    sprout_dub_move(d,to);state(d,0,0,-1,0);state(to,15,15,6,1);
    sprout_free(d);d=to;
    sprout_dub_undo(d);state(d,15,15,7,0);
    sprout_reset(d);render(d,Bar);assert(!memcmp(reference,left,sizeof left));

    // Replace a sounding clip and verify that its reader is released over
    // 192 samples, then that the next downbeat uses the new sign.
    sprout_reset(d);render(d,400);float prior=left[399];
    assert(sprout_dub_begin(d,11,0,0) && sprout_dub_file(d,0,16,minus,N,11,65));
    assert(sprout_dub_finish(d,11,1));render(d,300);
    assert(left[0]>.98f*prior && left[96]>0 && left[96]<.6f*prior);
    for(int i=191;i<300;i++)assert(left[i]==0);
    sprout_reset(d);render(d,400);assert(left[399]<-.01f);
    sprout_dub_undo(d);sprout_reset(d);render(d,Bar);assert(!memcmp(reference,left,sizeof left));

    // Fill all 512 timed entries. Successive complete 64-position edits
    // require room for both the pending and immediately preceding versions.
    sprout_dub_clear(d);
    for(int i=0;i<8;i++){
        sprout_dub_target(d,i%2);
        for(int j=0;j<FreeSteps;j++)assert(sprout_dub_file(d,j,FreeSteps,plus,96,20+i,40));
    }
    for(unsigned id=30;id<35;id++){
        assert(sprout_dub_begin(d,id,0,1));
        for(int j=0;j<FreeSteps;j++)assert(sprout_dub_file(d,j,FreeSteps,minus,96,id,40));
        assert(sprout_dub_finish(d,id,1));state(d,15,15,1,1);
    }
    sprout_dub_undo(d);state(d,15,15,1,0);
    sprout_free(d);
}
int main(void){
    for(int i=0;i<N;i++){plus[i]=.25f;minus[i]=-.25f;}
    materials();audible();timed();
    puts("PASS: all 8 sparse/full positions, atomic material takes, silence/cancel, undo, PCM isolation, release and transfer");
}
