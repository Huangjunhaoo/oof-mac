// Public API only. A square's voice has two distinct edges. Compare the
// actual long-press signal with that voice recorded in an otherwise empty
// bank, not just with counts or the identity of the most recent edit.
#include "Sprout.h"
#include <assert.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Frames=960, Listen=4608, Sounds=32 };
static float pcm[Frames],silence[Frames],expected[Sounds+1][Listen],got[Listen];
typedef struct { unsigned pass; int sound; } Take;
static Take active[8],prior[8];
static unsigned serial=100;

static void capture(DSP*d,unsigned id,int sound){
    for(int j=0;j<2;j++){
        for(int k=0;k<Frames;k++)
            pcm[k]=(k<128+sound*14+j*31?.25f:-.25f)*(j?-1.f:1.f);
        assert(sprout_material(d,pcm,Frames,48000,id));
    }
}
static void references(void){
    DSP*d=sprout_new();assert(d);
    for(int i=1;i<=Sounds;i++){
        capture(d,i,i);
        DubPreview*p=sprout_dub_preview(d,0,0);assert(p);
        sprout_preview_mono(p,expected[i],Listen);
        sprout_preview_free(p);
        assert(expected[i][300]>.01f && expected[i][300+Frames+1920]<-.01f);
        for(int j=1;j<i;j++)assert(memcmp(expected[j],expected[i],sizeof got));
        sprout_dub_clear(d);
    }
    sprout_free(d);
}
static void preview(DubPreview*p,int sound){
    assert(p && sound>0);
    for(int i=0;i<Listen;i+=73)
        sprout_preview_mono(p,got+i,Listen-i<73?Listen-i:73);
    assert(!memcmp(got,expected[sound],sizeof got));
    sprout_preview_free(p);
}
static void verify(DSP*d,int listen){
    int latest=-1,total=0;
    for(int g=0;g<2;g++){
        int present=0,restorable=0;
        for(int s=0;s<4;s++){
            int k=4*g+s;
            if(active[k].pass){
                present|=1<<s;total++;
                if(latest<0 || active[k].pass>active[latest].pass)latest=k;
                if(listen)preview(sprout_dub_preview(d,g,s),active[k].sound);
            }else if(listen)assert(!sprout_dub_preview(d,g,s));
            if(prior[k].pass)restorable|=1<<s;
        }
        assert(sprout_dub_mask(d,g)==present);
        assert(sprout_dub_group_layers(d,g)==__builtin_popcount(present));
        assert(sprout_dub_restore_mask(d,g)==restorable);
    }
    assert(sprout_dub_layers(d)==total);
    assert(sprout_material_count(d,0)+sprout_material_count(d,1)+sprout_material_count(d,2)==2*total);
    assert(sprout_dub_last_group(d)==(latest<0?-1:latest/4));
    assert(sprout_dub_last_slot(d)==(latest<0?-1:latest%4));
    assert(!!sprout_dub_can_restore(d)==(latest>=0 && prior[latest].pass));
}
static void put(DSP*d,int k,int sound){
    unsigned id=++serial;
    assert(sprout_dub_begin(d,id,k/4,k%4));
    capture(d,id,sound);
    assert(sprout_dub_finish(d,id,1));
    prior[k]=active[k];active[k]=(Take){id,sound};
}
static void undo(DSP*d,int k){
    int result=prior[k].pass?2:active[k].pass?1:0;
    assert(sprout_dub_undo_slot(d,k/4,k%4)==result);
    active[k]=prior[k];prior[k]=(Take){0};
}
static void guards(DSP*d){
    assert(!sprout_dub_undo_slot(NULL,0,0) && !sprout_dub_restore_mask(NULL,0));
    assert(!sprout_dub_restore_mask(d,-1) && !sprout_dub_restore_mask(d,2));
    assert(!sprout_dub_undo_slot(d,0,4) && !sprout_dub_undo_slot(d,1,-1));
    assert(!sprout_dub_undo_slot(d,-1,3) && !sprout_dub_undo_slot(d,2,0));
    assert(!sprout_dub_undo_slot(d,INT_MAX,INT_MIN));
    for(int cancel=0;cancel<2;cancel++){
        unsigned id=++serial;
        assert(sprout_dub_begin(d,id,1,2));
        if(cancel)capture(d,id,24);
        else assert(!sprout_material(d,silence,Frames,48000,id));
        for(int i=0;i<8;i++)assert(!sprout_dub_undo_slot(d,i/4,i%4));
        verify(d,1);
        assert(!sprout_dub_finish(d,id,!cancel));
        verify(d,1);
    }
}
int main(void){
    references();
    DSP*d=sprout_new();assert(d);
    sprout_dub_levels(d,0,0);sprout_material_variation(d,100);
    const int order[]={6,1,3,4,7,2,5,0};
    for(int i=0;i<8;i++)put(d,order[i],1+order[i]);
    verify(d,1);
    // Removing the first take must not undo the newest one or shift any
    // neighbor. A second click on the gap is a no-op, even in a full group.
    DubPreview*held=sprout_dub_preview(d,1,2);assert(held);
    undo(d,6);undo(d,6);verify(d,1);
    undo(d,1);undo(d,3);verify(d,1);
    // Automatic takes refill those exact holes, then spill to the other row.
    sprout_dub_target(d,0);
    for(int i=0;i<3;i++){
        int k=i==0?1:i==1?3:6;
        capture(d,++serial,10+i);
        active[k]=(Take){serial,10+i};
        verify(d,1);
    }
    preview(held,7);
    // Eight simultaneous backups, then rotate just one of them repeatedly.
    for(int i=7;i>=0;i--)put(d,order[i],13+i);
    verify(d,1);
    for(int i=0;i<6;i++)put(d,6,21+i);
    put(d,0,27);
    guards(d);
    DSP*next=sprout_new();assert(next);
    sprout_dub_move(d,next);
    assert(!sprout_dub_layers(d) && !sprout_dub_restore_mask(d,0) && !sprout_dub_restore_mask(d,1));
    sprout_free(d);d=next;verify(d,1);
    held=sprout_dub_preview(d,1,2);assert(held);
    undo(d,6);verify(d,1);preview(held,26);
    assert(active[6].sound==25);
    undo(d,6);verify(d,1); // No second history behind the previous take.
    put(d,6,28);verify(d,1);
    for(int i=1;i<8;i++){undo(d,order[i]);verify(d,1);}
    // A short deterministic model check exercises holes and version wraps.
    uint32_t seed=29;
    for(int j=0;j<512;j++){
        seed=1664525u*seed+1013904223u;
        int k=seed>>29;
        if(seed&128)put(d,k,1+((seed>>16)%Sounds));
        else undo(d,k);
        verify(d,j%23==0);
    }
    sprout_dub_clear(d);
    memset(active,0,sizeof active);memset(prior,0,sizeof prior);
    verify(d,1);
    for(int i=0;i<8;i++)undo(d,i);
    // User's 8/8 example: main 4 is selected while detail 4 is newest.
    for(int i=0;i<8;i++)put(d,i,i+1);
    assert(sprout_dub_last_group(d)==1 && sprout_dub_last_slot(d)==3);
    undo(d,3);verify(d,1);
    assert(sprout_dub_mask(d,0)==7 && sprout_dub_mask(d,1)==15);
    put(d,3,12);put(d,3,13);put(d,7,14);
    undo(d,3);verify(d,1);
    assert(active[3].sound==12 && active[7].sound==14 && prior[7].sound==8);
    puts("PASS: main 4 removal and restoration leave newest detail 4 and its history intact");
    sprout_free(d);
    puts("PASS: selected undo, sparse refill, eight independent histories, recording guards, pool transfer, held preview and isolated PCM");
    return 0;
}
