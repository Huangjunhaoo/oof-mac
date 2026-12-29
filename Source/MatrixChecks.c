// Offline stereo probes. Traverse every A / B / A+B assignment, first
// checking transparency while idle, then stressing rapid live edits.
// Per-effect wet isolation and send semantics are in RoutingChecks.swift.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

enum { block=32, slice=3000 };
static DSP *lane(int side){
    DSP *d=sprout_new();
    assert(d);
    float l[slice],r[slice];
    for(int i=0;i<16;i++){
        for(int j=0;j<slice;j++){
            float tone=.21f*sinf(.013f*(i+1+side)*j)*expf(-3.5f*j/slice);
            l[j]=side?-.3f*tone:tone;
            r[j]=side?tone:.17f*tone;
        }
        assert(sprout_add(d,l,r,slice,48000,0));
    }
    sprout_set(d,0,2400);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,8,731);sprout_set(d,12,16);sprout_set(d,31,16);
    sprout_prepare(d);
    return d;
}
int main(void){
    DSP *a=lane(0),*b=lane(1);
    int count=1;
    for(int key=RouteThin;key<=RouteLast;key++)count*=3;
    count*=3; // Z is appended after the original contiguous route block.
    float l[block],r[block],dry[2][slice*16];
    sprout_pair(a,b);
    sprout_reset(a);
    sprout_run(a,slice*16,dry[0],dry[1]);
    assert(fabsf(dry[0][40])>.001f && fabsf(dry[1][40])>.001f);
    for(int wet=0;wet<=1;wet++){
        if(wet){
            sprout_set(a,RoomKey,81);sprout_set(a,FXLow,58);sprout_set(a,FXHigh,-36);
            sprout_glue(a,1);sprout_set(a,FXModDepth,94);
            sprout_set(a,FXModRate,440);
            sprout_set(a,7,2);sprout_set(a,26,1);
        }
        sprout_reset(a);
        for(int i=0;i<count;i++){
            // 2741 is coprime to every power of 3. Large strides vary
            // multiple simultaneous assignments without visiting any twice.
            int patch=(int)(2741LL*i%count);
            for(int key=RouteThin;key<=RouteLast;key++,patch/=3){
                int route=1+patch%3;
                sprout_set(a,key,route);
                assert(sprout_get(a,key)==route);
            }
            sprout_set(a,RouteResonate,1+patch%3);
            assert(sprout_get(a,RouteResonate)==1+patch%3);
            if(wet && i%501==0){
                int phase=i/501;
                sprout_set(a,FXDivision,phase%9);
                sprout_set(a,FXResMode,phase%10);sprout_set(a,FXResColor,phase%5);
                // Exercise register jumps independently of mode, including
                // a maximum-level send while the downstream routes change.
                sprout_set(a,FXResOctave,(phase/3)%5-2);
                sprout_set(a,FXResRoot,phase%12);sprout_set(a,FXResRange,3);
                sprout_set(a,FXResDensity,100);sprout_set(a,FXResLevel,phase%7?150:0);
                sprout_set(a,ResonateGate,phase%4!=0);
                sprout_set(a,FXEchoColorType,phase%8);
                sprout_set(a,FXEchoColor,phase%5?100:0);
                sprout_set(a,21,phase%2);sprout_set(a,34,(phase/2)%2);
                sprout_set(a,14,phase%4==1);sprout_set(a,19,phase%4==2);
                sprout_set(a,24,phase%4==0);sprout_set(a,25,phase%4==3);
                sprout_set(a,28,1);
            }
            sprout_run(a,block,l,r);
            for(int j=0;j<block;j++){
                int t=(i*block+j)%(slice*16);
                if(!wet)assert(l[j]==dry[0][t] && r[j]==dry[1][t]);
                assert(isfinite(l[j]) && isfinite(r[j]) && fabsf(l[j])<.991f && fabsf(r[j])<.991f);
            }
        }
    }
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
    printf("PASS: %d route combinations, dry transparency and finite peak-bounded live switching\n",count);
}
