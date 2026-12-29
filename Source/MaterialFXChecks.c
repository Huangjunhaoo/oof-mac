// The test material is a rising ramp. Direction, acceleration and repeat
// spacing can be observed at the audio output without exposing DSP state.
#include "Sprout.h"
#include <assert.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Notes=16, Step=6000, Frames=Notes*Step, Length=16000 };
static float clip[Length],l[2*Frames],r[2*Frames],dry[Frames],wet[Frames],take[2*Frames];

static DSP* fixture(void){
    DSP*d=sprout_new();assert(d);
    float position[Notes],velocity[Notes],cue[480];
    for(int i=0;i<480;i++)cue[i]=.37f*(1.f-i/480.f);
    for(int j=0;j<Notes;j++){
        assert(sprout_add(d,cue,cue,480,48000,0));
        position[j]=j/(float)Notes;velocity[j]=.9f;
    }
    for(int i=0;i<Length;i++)clip[i]=.28f+.54f*i/Length;
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,8,731);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,Notes,position,velocity));
    sprout_prepare(d);sprout_material_style(d,0);sprout_material_mix(d,100,1);
    return d;
}
static void render(DSP*d,int frames,int block){
    sprout_reset(d);
    for(int i=0;i<frames;i+=block)
        sprout_run(d,frames-i<block?frames-i:block,l+i,r+i);
    for(int i=0;i<frames;i++)assert(isfinite(l[i]) && fabsf(l[i])<.991f && isfinite(r[i]) && fabsf(r[i])<.991f);
}
static int modified(DSP*d,int amount){
    sprout_material_variation(d,amount);render(d,Frames,237);
    assert(sprout_material_hits(d)==Notes && sprout_get(d,CookHits)==Notes);
    int changed=0;
    for(int i=0;i<Notes;i++){
        int at=i*Step+256;
        changed+=memcmp(dry+at,l+at,(Step-256)*sizeof(float))!=0;
    }
    return changed;
}
static int shapes(DSP*d){
    int changed=0,reversed=0,rolls=0,faster=0,stereo=0,seam=0;
    // Probe several seeds. The reader suite separately checks the speed
    // map of each of the ten effects. Here we measure the actual output.
    for(int pass=0;pass<12;pass++){
        sprout_set(d,8,731+pass);render(d,Frames,157);
        int divisions[Notes]={0};
        for(int j=1;j<Notes;j++){
            const float*a=l+j*Step;
            assert(a[96]>.005f);
            for(int k=1;k<Step;k++)assert(fabsf(a[k]-a[k-1])<.024f);
            float slope=a[820]-a[520];
            reversed+=slope<0;
            if(slope>1.1f*(dry[j*Step+820]-dry[j*Step+520]) &&
                    a[820]-a[670]>a[670]-a[520])faster++;
            changed+=memcmp(a+256,dry+j*Step+256,(Step-256)*sizeof(float))!=0;
            stereo+=memcmp(a,r+j*Step,Step*sizeof(float))!=0;
            for(int count=2;count<=6;count++){
                if(count==5)continue;
                int period=Step/count;
                if(a[period-1]==0 && a[period]==0 && a[period+96]>.005f){
                    divisions[j]=count;
                    if(pass==0)seam=j*Step+period;
                    rolls++;break;
                }
            }
        }
        sprout_set(d,0,900);render(d,8000*Notes,157);
        for(int j=1;j<Notes;j++)if(divisions[j]){
            int at=8000*j+(int)round(8000./divisions[j]);
            assert(l[at-1]==0 && l[at]==0 && l[at+96]>.005f);
        }
        sprout_set(d,0,1200);
    }
    assert(reversed && rolls && faster && stereo && changed==12*(Notes-1));
    sprout_set(d,8,731);
    printf("PASS: material FX, %d reverse slopes, %d rolls, %d rising speeds, %d wide hits, 120/90 BPM\n",
           reversed,rolls,faster,stereo);
    return seam;
}
static void short_clip(DSP*d){
    sprout_dub_clear(d);sprout_material_mix(d,100,1);
    assert(sprout_material(d,clip,576,48000,24));
    sprout_material_variation(d,100);render(d,Frames,131);
    assert(sprout_material_hits(d)==Notes);
    for(int j=1;j<Notes;j++){
        assert(l[j*Step+96]>.01f);
        // The short slot can now stretch or freeze; all seam transitions
        // are still bounded and the output must stay finite.
        for(int t=1;t<Step;t++)assert(fabsf(l[j*Step+t]-l[j*Step+t-1])<.05f);
    }
    sprout_material_style(d,3);sprout_material_density(d,0);
    render(d,Frames,167);assert(!sprout_material_hits(d));
}
int main(void){
    DSP*d=fixture();
    assert(sprout_material(d,clip,Length,48000,8));
    render(d,Frames,127);memcpy(dry,l,sizeof dry);
    assert(!modified(d,INT_MIN) && !modified(d,0) && !memcmp(dry,l,sizeof dry));
    int low=modified(d,20),mid=modified(d,55);
    assert(low<mid && mid<Notes && modified(d,100)==Notes);
    memcpy(wet,l,sizeof wet);
    sprout_material_variation(d,INT_MAX);render(d,2*Frames,509);
    assert(!memcmp(wet,l,sizeof wet));
    assert(!memcmp(wet+Step,l+Frames+Step,(Frames-Step)*sizeof(float)));
    int seam=shapes(d);
    assert(seam>0);
    sprout_material_exclude(d,1);
    render(d,Frames,256);assert(!memcmp(dry,l,sizeof dry) && !memcmp(l,r,sizeof dry));
    sprout_material_exclude(d,0);
    render(d,Frames,256);assert(!memcmp(wet,l,sizeof wet));
    sprout_set(d,6,0);render(d,2*Frames,257);
    assert(memcmp(l+Step,l+Frames+Step,(Frames-Step)*sizeof(float)));
    sprout_set(d,6,1);sprout_reset(d);
    // Moving the knob mid-stroke only affects the next onset.
    sprout_run(d,803,l,r);sprout_material_variation(d,0);
    sprout_run(d,Frames-803,l+803,r+803);
    assert(!memcmp(l,wet,Step*sizeof(float)));
    assert(!memcmp(l+2*Step,dry+2*Step,(Frames-2*Step)*sizeof(float)));
    sprout_material_mix(d,100,0);sprout_material_variation(d,100);
    render(d,Frames,179);assert(sprout_copy(d,take,Frames)==Frames);
    for(int i=0;i<Frames;i++)assert(l[i]==take[2*i] && r[i]==take[2*i+1]);
    // Undo 60 frames before a repeat must not start a new grain during release.
    int stop=seam-60,end=seam+Step-seam%Step;
    sprout_reset(d);sprout_run(d,stop,l,r);sprout_dub_undo(d);
    sprout_run(d,end-stop,l+stop,r+stop);
    for(int i=seam;i<end;i++)assert(l[i]==0);
    // Dry-only a non-contiguous slot in the second group, at full depth.
    assert(sprout_dub_begin(d,32,1,3));
    assert(sprout_material(d,clip,Length,48000,32));
    assert(sprout_dub_finish(d,32,1));
    sprout_material_mix(d,100,1);sprout_material_exclude(d,1<<7);
    render(d,Frames,223);assert(!memcmp(l,dry,sizeof dry) && !memcmp(l,r,sizeof dry));
    sprout_material_exclude(d,1<<6);
    render(d,Frames,223);assert(memcmp(l,dry,sizeof dry));
    sprout_dub_clear(d);sprout_material_exclude(d,0);
    // A conventional timed overdub bypasses variation even at full scale.
    assert(sprout_dub_file(d,0,16,clip,Length,16,75));
    render(d,Frames,173);memcpy(dry,l,sizeof dry);
    sprout_material_variation(d,0);render(d,Frames,421);
    assert(!memcmp(l,dry,sizeof dry) && !sprout_material_hits(d));
    short_clip(d);
    sprout_free(d);
    printf("PASS: material FX, %d/%d/%d edits at 20/55/100, zero null, lock, live edit, take, undo, timed dub\n",
           low,mid,Notes);
}
