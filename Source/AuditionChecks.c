// Isolated monitoring checks. No device, file I/O, or microphone access.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { N=2048, Frames=16*3000, First=300, Fade=192 };
static float plus[N],minus[N],l[Frames],r[Frames],dry[Frames],take[Frames*2],saved[Frames*2];

static DSP* fixture(void){
    DSP*d=sprout_new();assert(d);
    for(int i=0;i<16;i++)assert(sprout_add(d,plus,plus,N,48000,0));
    sprout_set(d,0,2400);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);
    assert(sprout_dub_begin(d,8,1,3));
    assert(sprout_material(d,minus,N,48000,8));
    assert(sprout_material(d,plus,N,48000,8));
    assert(sprout_dub_finish(d,8,1));
    assert(sprout_dub_begin(d,16,0,3));
    assert(sprout_material(d,plus,N,48000,16));
    assert(sprout_dub_finish(d,16,1));
    assert(sprout_dub_last_group(d)==0);
    // A muted group can still be checked, without changing its fader.
    sprout_material_mix(d,0,0);
    sprout_dub_levels(d,100,0);
    sprout_material_variation(d,100);
    return d;
}
static void snapshot(void){
    DSP*d=fixture();
    assert(!sprout_dub_preview(d,0,0) && !sprout_dub_preview(d,2,3));
    assert(!sprout_dub_preview(d,-1,3) && !sprout_dub_preview(d,1,4));
    DubPreview*p=sprout_dub_preview(d,1,3);
    assert(p);
    // Replace, then undo. Held audio owns a private copy in original order.
    assert(sprout_dub_begin(d,24,1,3));
    assert(sprout_material(d,plus,N,48000,24));
    assert(sprout_dub_finish(d,24,1));
    DubPreview*changed=sprout_dub_preview(d,1,3);
    sprout_preview_mono(changed,r,N);assert(r[First]>.05f);
    sprout_preview_free(changed);
    assert(sprout_dub_can_restore(d));
    sprout_dub_undo(d);
    DubPreview*undo=sprout_dub_preview(d,1,3);
    assert(undo);sprout_free(d);
    sprout_preview_mono(p,l,Frames);
    for(int i=0;i<Frames;i+=37)sprout_preview_mono(undo,r+i,Frames-i<37?Frames-i:37);
    assert(!memcmp(l,r,sizeof l));
    assert(l[First]<-.05f && l[First+N+1920]>.05f);
    assert(l[First+N*2+1920+7680]==l[First]);
    for(int i=1;i<Frames;i++)assert(isfinite(l[i]) && fabsf(l[i])<.63f && fabsf(l[i]-l[i-1])<.02f);
    sprout_preview_release(p);sprout_preview_mono(p,l,N);
    for(int i=Fade;i<N;i++)assert(!l[i]);
    sprout_preview_free(p);sprout_preview_free(undo);
}
static void monitor(void){
    DSP*d=fixture();
    sprout_reset(d);sprout_run(d,Frames,l,r);
    memcpy(dry,l,sizeof l);
    assert(sprout_copy(d,saved,Frames)==Frames);
    assert(dry[First]>.01f);
    sprout_reset(d);
    sprout_preview_publish(d,sprout_dub_preview(d,1,3));
    sprout_run(d,N/2,l,r);
    assert(l[First]<-.05f && l[First]==r[First]);
    sprout_preview_publish(d,NULL);
    sprout_run(d,Frames-N/2,l+N/2,r+N/2);
    int resume=N/2+Fade;
    assert(!memcmp(l+resume,dry+resume,(Frames-resume)*sizeof(float)));
    for(int i=N/2;i<resume;i++)assert(fabsf(l[i]-l[i-1])<.02f);
    assert(sprout_copy(d,take,Frames)==Frames && !memcmp(saved,take,sizeof saved));
    assert(sprout_dub_last_group(d)==0 && sprout_dub_layers(d)==2);
    sprout_reset(d);
    sprout_preview_publish(d,sprout_dub_preview(d,1,3));
    sprout_preview_publish(d,NULL); // Released before the first output block.
    sprout_run(d,N,l,r);assert(!memcmp(dry,l,sizeof plus));
    // Repeated presses, replacements and releases with tiny blocks.
    for(int i=0;i<256;i++){
        sprout_preview_publish(d,sprout_dub_preview(d,i%2,3));
        sprout_run(d,1+(i*19)%361,l,r);
        if(i%3){sprout_preview_publish(d,NULL);sprout_run(d,58,l,r);}
    }
    sprout_preview_publish(d,sprout_dub_preview(d,1,3));
    sprout_run(d,1024,l,r);sprout_run(d,1024,l,r);assert(l[First]<-.05f);
    // With solo latched, release must restore that exact monitor, including
    // stereo movement. The selected slot bypasses variation while held.
    sprout_material_mix(d,75,1);sprout_dub_levels(d,100,100);
    sprout_reset(d);sprout_run(d,Frames,dry,saved);
    assert(sprout_material_hits(d)>0);
    sprout_reset(d);sprout_preview_publish(d,sprout_dub_preview(d,1,3));
    sprout_run(d,N,l,r);assert(l[First]<-.05f && l[First]==r[First]);
    sprout_preview_publish(d,NULL);
    sprout_run(d,Frames-N,l+N,r+N);
    for(int i=N+Fade;i<Frames;i++){assert(l[i]==dry[i] && r[i]==saved[i]);}
    sprout_free(d);
}
int main(void){
    for(int i=0;i<N;i++){plus[i]=.24f;minus[i]=-.24f;}
    snapshot();monitor();
    puts("PASS: dry layer audition, sparse slots, order, undo, idle loop, monitor fades, solo restore and intact take");
    return 0;
}
