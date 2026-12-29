#include "Sprout.h"
#include <stdlib.h>
#include <stdio.h>
#include <assert.h>
#include <math.h>
int main(void){
  float ref[5000]={0}, a[517], b[517];
  float*out=calloc(2*1152016,sizeof(float));
  for(int k=0;k<4;k++){
    DSP*d=sprout_new();
    int count=(int[]){7,16,32,128}[k];
    for(int i=0;i<count;i++)assert(sprout_add(d,ref,ref,16+i*28,44100,0));
    sprout_set(d,12,k==0?16:count);sprout_set(d,11,k==0);
    sprout_prepare(d);
    DSP *second=sprout_new();
    for(int i=0;i<16;i++)assert(sprout_add(second,ref,ref,2100+i*147,48000,0));
    sprout_set(second,12,16);sprout_set(second,11,k!=0);
    sprout_prepare(second);
    sprout_pair(d,second);
    for(int p=0;p<2;p++){
      sprout_reset(d);
      sprout_set(d,0,p?2400:400);
      for(int j=0;j<5200;j++){
        for(int q=1;q<6;q++)sprout_set(d,q,(j*7+q)%101);
        sprout_set(d,7,j%3==2?2:0);sprout_set(d,19,j%29<13);sprout_set(d,13,j%11==0);sprout_set(d,14,j%21<8);sprout_set(d,15,j%23);
        sprout_set(d,26,j%400<160);
        if(j%340==0)sprout_meter(d,(int[]){0,3*256+1,5*256+9,7*256+21,7*256+41,5*256+5}[(j/340)%6],1);
        sprout_set(d,42,(j/400)%7);sprout_set(d,43,(j/800)%2);
        if(j%761==4)sprout_set(d,28,1);
        sprout_set(d,PedalKey+4,64+(j*11)%974);
        if(j%94==1)sprout_set(d,21,1);
        if(j%94==77)sprout_set(d,21,0);
        sprout_set(d,PedalKey+16,j%128);sprout_set(d,RoomKey,(j/15)%101);
        sprout_glue(d,(float)((j*31)%101)/100.f);
        sprout_track_gain(d,j%101);sprout_track_gain(second,100-(j%101));
        for(int q=1;q<5;q++)sprout_set(second,q,(j*11+q)%101);
        sprout_meter(second,sprout_get(d,MeterRequest),1);
        sprout_set(d,39,(j%241)-120);
        sprout_set(d,40,j%9==1);
        if(j%173==5)sprout_set(d,34,1);
        if(j%173==140)sprout_set(d,34,0);
        sprout_set(d,24,j%23<5);sprout_set(d,25,j%59<7);
        sprout_run(d,517,a,b);
        assert(sprout_get(d,35)>=0 && sprout_get(d,22)>=0 && sprout_get(d,41)>=0);
        if(j%512==0&&sprout_saved_frames(d)>0)assert(sprout_copy(d,out,1152016)>0);
        for(int n=0;n<517;n++)assert(a[n]==0&&b[n]==0);
      }
      // At 40 BPM the above gestures are faster than a single 7/4 bar.
      // Only a complete take in the final signature may become available.
      sprout_meter(d,7*256+21,1);
      sprout_meter(second,7*256+21,1);
      for(int t=0;t<3300 && (sprout_get(d,31)!=28 || !sprout_saved_frames(d));t++){
         sprout_run(d,517,a,b);
         for(int i=0;i<517;i++)assert(a[i]==0 && b[i]==0);
      }
      int steps=sprout_get(d,TakeSteps);
      assert(sprout_get(d,31)==28 && steps%28==0 && steps>=28 && steps<=64);
      assert(sprout_saved_frames(d)==steps*(p?3000:18000));
      assert(sprout_copy(d,out,1152016)==sprout_saved_frames(d));
    }
    sprout_pair(d,NULL);
    sprout_free(second);
    sprout_free(d);
  }
  // Silent take: transport with a real, non-integral meter duration must
  // remain sample-exact over several wraps, even when its pulse changes.
  DSP *freeTake=sprout_new();
  assert(sprout_add(freeTake,ref,ref,5000,48000,0));
  sprout_set(freeTake,11,1);sprout_set(freeTake,31,12);
  float first=0,level=1;
  assert(sprout_phrase(freeTake,1,1,&first,&level));
  assert(!sprout_timing(freeTake,576001,960));
  assert(sprout_timing(freeTake,575997,960));
  assert(!sprout_speech(freeTake,ref,ref,5000,48000));
  sprout_set(freeTake,0,960);sprout_set(freeTake,1,100);
  sprout_prepare(freeTake);
  sprout_reset(freeTake);
  for(int t=0;t<3;t++){
      if(t==1)sprout_set(freeTake,28,1);
      for(int left=575997;left>0;left-=517){
          int n=left<517?left:517;
          sprout_run(freeTake,n,a,b);
          for(int i=0;i<n;i++)assert(a[i]==0&&b[i]==0);
      }
      assert(sprout_saved_frames(freeTake)==575997);
      assert(sprout_get(freeTake,CookHits)==1);
  }
  sprout_set(freeTake,0,400);
  for(int left=1152000;left>0;left-=517)sprout_run(freeTake,left<517?left:517,a,b);
  assert(sprout_copy(freeTake,out,1152016)==1152000);
  sprout_meter(freeTake,7*256+21,1);
  sprout_run(freeTake,1,a,b);
  assert(sprout_get(freeTake,31)==28 && sprout_saved_frames(freeTake)==0);
  // Reuse real transport states with silent input, including voice readers
  // still active when the owner switches decks or pops the last layer.
  DSP*other=sprout_new();
  assert(sprout_add(other,ref,ref,5000,48000,0));
  sprout_set(other,11,1);sprout_set(other,12,16);sprout_set(other,0,2400);
  sprout_prepare(other);
  sprout_live_level(freeTake,55);
  LiveClock now=sprout_live_clock(freeTake);
  assert(sprout_live_push(freeTake,now.epoch,now.tick+1,ref,5000,48000));
  assert(!sprout_live_push(freeTake,now.epoch,now.tick+1,ref,5000,48000));
  assert(sprout_dub_push(freeTake,now.epoch,now.tick+2,ref,5000,44100,6,55));
  for(int i=0;i<82;i++)sprout_run(freeTake,517,a,b);
  assert(sprout_live_hits(freeTake)==2);
  sprout_live_level(freeTake,0);
  assert(sprout_dub_last_group(freeTake)==0);
  for(int k=1;k<=8;k++){
      if(k==6)continue; // pass 6 already came from the mic
      sprout_dub_target(freeTake,k==1);
      for(int j=0;j<28;j++){
          assert(sprout_dub_file(freeTake,j,28,ref,5000,k,55));
          sprout_dub_target(freeTake,k!=1);
      }
      assert(sprout_dub_last_group(freeTake)==(k==1 || k>=5));
  }
  assert(sprout_dub_layers(freeTake)==8 && !sprout_dub_file(freeTake,8,28,ref,5000,9,55));
  assert(sprout_dub_group_layers(freeTake,0)==4 && sprout_dub_group_layers(freeTake,1)==4);
  sprout_dub_move(freeTake,other);
  assert(!sprout_dub_layers(freeTake) && sprout_dub_layers(other)==8 && sprout_dub_last_group(other)==1);
  sprout_reset(other);
  for(int k=0;k<180;k++){
      sprout_run(other,517,a,b);
      for(int j=0;j<517;j++)assert(a[j]==0&&b[j]==0);
      if(k==10){
          sprout_dub_undo(other);
          assert(sprout_dub_group_layers(other,0)==4 && sprout_dub_group_layers(other,1)==3);
      }
      sprout_dub_levels(other,k,100-k);
      if(k==86)sprout_dub_clear(other);
  }
  assert(!sprout_dub_layers(other) && sprout_dub_last_group(other)==-1);
  // Use every phase of all eight layers, including the highest depth bit.
  for(int k=0;k<8;k++){
      sprout_dub_target(other,k%2);
      for(int j=0;j<FreeSteps;j++)assert(sprout_dub_file(other,j,FreeSteps,ref,5000,20+k,55));
      assert(sprout_dub_layers(other)==k+1);
  }
  assert(!sprout_dub_file(other,0,FreeSteps,ref,5000,29,55));
  for(int k=7;k>=0;k--){
      assert(sprout_dub_last_group(other)==k%2);
      sprout_dub_undo(other);
      assert(sprout_dub_layers(other)==k);
  }
  assert(sprout_dub_last_group(other)==-1);
  puts("PASS: 4+4 dub groups, fallback, stable pass targets, transfer, 512 positions and LIFO");
  sprout_free(other);
  sprout_free(freeTake);
  free(out);
  puts("PASS: paired tracks, zero input, stereo buffers, extreme tempos, compare & repeat toggles under ASan and UBSan");
}
