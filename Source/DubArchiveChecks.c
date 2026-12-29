// Project recall through the public API. Only synthetic probes in memory.
#include "Sprout.h"
#include <assert.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { Rate=48000, Hit=960, Hold=3*Rate, Frames=2*16*6000 };
static float pulse[Hit],tone[Hold],l[Frames],r[Frames],a[Frames],b[Frames];
typedef struct {unsigned char*data;int bytes;} Image;

static DSP*fixture(void){
    DSP*d=sprout_new();assert(d);
    float at[16],level[16];
    for(int i=0;i<16;i++){
        assert(sprout_add(d,pulse,pulse,Hit,Rate,0));
        at[i]=i/16.f;level[i]=.8f;
    }
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,16,at,level));
    sprout_prepare(d);
    sprout_material_mix(d,100,1);sprout_material_style(d,0);
    sprout_material_spread(d,82);sprout_material_variation(d,47);
    return d;
}
static Image save(DSP*d){
    int n=sprout_dub_archive_size(d);assert(n>=36);
    unsigned char*p=malloc(n+2);assert(p);
    p[0]=0xab;p[n+1]=0xcd;
    assert(sprout_dub_archive_write(d,p+1,n));
    assert(p[0]==0xab && p[n+1]==0xcd);
    return (Image){p+1,n};
}
static void drop(Image im){free(im.data-1);}
static void identical(DSP*d,Image im){
    Image again=save(d);
    assert(im.bytes==again.bytes && !memcmp(im.data,again.data,im.bytes));
    drop(again);
}
static void render(DSP*d,int step){
    sprout_reset(d);
    for(int i=0;i<Frames;i+=step)sprout_run(d,Frames-i<step?Frames-i:step,l+i,r+i);
    for(int i=0;i<Frames;i++)assert(isfinite(l[i]) && isfinite(r[i]));
}
static void*play(void*arg){render(arg,197);return NULL;}
static void compare(DSP*d,DSP*copy,Image im){
    // Saving while the audio worker runs must leave its readers undisturbed.
    pthread_t t;assert(!pthread_create(&t,NULL,play,d));
    for(int k=0;k<10;k++)identical(d,im);
    assert(!pthread_join(t,NULL));
    memcpy(a,l,sizeof a);memcpy(b,r,sizeof b);
    render(copy,283);
    assert(!memcmp(a,l,sizeof a) && !memcmp(b,r,sizeof b));
    double power=0;for(int i=0;i<Frames;i++)power+=l[i]*l[i]+r[i]*r[i];
    assert(power>1);identical(copy,im);
}
static void empty(void){
    DSP*d=fixture(),*copy=fixture();
    Image im=save(d);
    assert(im.bytes==36 && sprout_dub_archive_read(copy,im.data,im.bytes));
    assert(!sprout_dub_layers(copy));identical(copy,im);
    assert(!sprout_dub_archive_size(NULL) && !sprout_dub_archive_write(NULL,im.data,im.bytes));
    assert(!sprout_dub_archive_read(NULL,im.data,im.bytes));
    assert(!sprout_dub_archive_read(d,NULL,im.bytes) && !sprout_dub_archive_write(d,NULL,im.bytes));
    assert(!sprout_dub_archive_read(d,im.data,INT_MAX) && !sprout_dub_archive_read(d,im.data,-1));
    assert(!sprout_dub_archive_write(d,im.data,INT_MAX) && !sprout_dub_archive_write(d,im.data,-1));
    sprout_live_level(d,80);
    assert(!sprout_dub_archive_size(d) && !sprout_dub_archive_write(d,im.data,im.bytes));
    sprout_live_level(d,0);
    assert(sprout_dub_begin(d,8,1,2));
    assert(sprout_material(d,pulse,Hit,Rate,8));
    assert(!sprout_dub_archive_size(d) && !sprout_dub_archive_write(d,im.data,im.bytes));
    assert(!sprout_dub_finish(d,8,0));identical(d,im);
    render(d,211);assert(!sprout_dub_archive_read(d,im.data,im.bytes));
    drop(im);sprout_free(d);sprout_free(copy);
}
static void commit(DSP*d,int layer,unsigned id,int kind){
    assert(sprout_dub_begin(d,id,layer/4,layer%4));
    if(kind==0){
        assert(sprout_dub_file(d,2,7,pulse,Hit,id,43));
        assert(sprout_dub_file(d,4,7,pulse,Hit,id,99));
    }else if(kind==1){
        assert(sprout_material(d,tone,Hold,Rate,id));
    }else{
        for(int i=0;i<kind;i++)assert(sprout_material(d,pulse,Hit,Rate,id));
    }
    assert(sprout_dub_finish(d,id,1));
}
static void recalled(void){
    DSP*d=fixture(),*copy=fixture();
    commit(d,7,8,4);commit(d,0,16,1);commit(d,3,24,0);commit(d,5,32,24);
    commit(d,7,40,2);
    assert(sprout_dub_can_restore(d));
    sprout_dub_levels(d,58,37);sprout_dub_target(d,1);
    Image im=save(d);
    assert(!sprout_dub_archive_write(d,im.data,im.bytes-1));
    assert(!sprout_dub_archive_write(d,im.data,im.bytes+1));
    assert(!sprout_dub_archive_read(d,im.data,im.bytes));
    assert(sprout_dub_archive_read(copy,im.data,im.bytes));
    assert(sprout_dub_mask(copy,0)==9 && sprout_dub_mask(copy,1)==10);
    assert(sprout_material_count(copy,3)==1 && !sprout_dub_can_restore(copy));
    for(int g=0;g<2;g++)assert(!sprout_dub_restore_mask(copy,g));
    DubPreview*p=sprout_dub_preview(d,0,0),*q=sprout_dub_preview(copy,0,0);
    assert(p && q);
    sprout_preview_mono(p,l,Hold);sprout_preview_mono(q,r,Hold);
    assert(!memcmp(l,r,Hold*sizeof(float)) && fabsf(r[Hold-500])>.0001f);
    sprout_preview_free(p);sprout_preview_free(q);
    compare(d,copy,im);drop(im);
    // A restarted Swift controller begins at pass 8 again.
    assert(sprout_material(copy,pulse,Hit,Rate,8));
    assert(sprout_dub_mask(copy,1)==11 && sprout_dub_undo_slot(copy,1,0)==1);
    commit(copy,0,16,3);
    assert(sprout_dub_undo_slot(copy,0,0)==2 && sprout_material_count(copy,3)==1);
    int newest[]={7,5,3,0};
    for(int i=0;i<4;i++){
        assert(4*sprout_dub_last_group(copy)+sprout_dub_last_slot(copy)==newest[i]);
        sprout_dub_undo(copy);
    }
    assert(!sprout_dub_layers(copy));
    sprout_free(d);sprout_free(copy);
}
static void timed(void){
    DSP*d=fixture(),*copy=fixture();
    sprout_material_mix(d,100,0);sprout_material_mix(copy,100,0);
    for(int i=0;i<8;i++){
        sprout_dub_target(d,i%2);
        for(int j=0;j<FreeSteps;j++)assert(sprout_dub_file(d,j,FreeSteps,pulse,96,8*(i+1),25+5*i));
    }
    Image im=save(d);
    assert(sprout_dub_archive_read(copy,im.data,im.bytes));
    assert(sprout_dub_mask(copy,0)==15 && sprout_dub_mask(copy,1)==15);
    compare(d,copy,im);drop(im);sprout_free(d);sprout_free(copy);
}
// Recompute the format's CRC independently to exercise decoder invariants
// even when the container itself has a valid checksum.
static void word(unsigned char*p,int i,uint32_t val){memcpy(p+4*i,&val,4);}
static void repair(Image im){
    uint32_t crc=UINT32_MAX;
    for(int i=16;i<im.bytes;i++){
        crc^=im.data[i];
        for(int j=0;j<8;j++)crc=(crc>>1)^((crc&1)?0xedb88320u:0);
    }
    word(im.data,3,~crc);
}
static void corrupt(void){
    DSP*d=fixture(),*copy=fixture();commit(d,0,8,2);
    Image ok=save(d),bad=save(d);
    assert(!sprout_dub_archive_read(copy,ok.data,ok.bytes-1));
    assert(!sprout_dub_archive_read(copy,ok.data,ok.bytes+1));
    for(int i=0;i<ok.bytes;i+=257){
        ok.data[i]^=1;assert(!sprout_dub_archive_read(copy,ok.data,ok.bytes));ok.data[i]^=1;
    }
    enum { First=9, Second=First+18+Hit };
    const uint32_t changes[][2]={
        {1,3},{2,UINT32_MAX},{4,44100},{5,101},{6,2},{7,17},{8,UINT32_MAX},{8,1},
        {First,UINT32_MAX},{First+1,8},{First+2,24},{First+3,0},{First+4,2},
        {First+5,4},{First+6,UINT32_MAX},{First+7,0x7fc00000},{First+8,0x40000000},
        {Second,0},{Second+1,1},{Second+2,0},{Second+2,4},{Second+6,0},
        {Second+18+100,0x7f800000},{Second+18+201,0x40000000}
    };
    for(unsigned i=0;i<sizeof changes/sizeof changes[0];i++){
        memcpy(bad.data,ok.data,ok.bytes);
        word(bad.data,changes[i][0],changes[i][1]);repair(bad);
        assert(!sprout_dub_archive_read(copy,bad.data,bad.bytes) && !sprout_dub_layers(copy));
    }
    assert(sprout_dub_archive_read(copy,ok.data,ok.bytes));
    identical(copy,ok);drop(ok);drop(bad);sprout_free(d);sprout_free(copy);
}
int main(void){
    for(int i=0;i<Hit;i++)pulse[i]=.37f*(1.f-i/(float)Hit);
    for(int i=0;i<Hold;i++)tone[i]=.28f*cosf(i*6.28318530718f*191/Rate);
    empty();recalled();timed();corrupt();
    puts("PASS: dub archive sparse & full, long PCM, timed passes, playback, deterministic recall, undo and malformed files");
}
