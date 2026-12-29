#pragma once
#include "MaterialCharacter.h"

// Rare fallback for a strong consonant followed by a much quieter vowel.
// Reuse the 48 kHz periodicity test on two 40 ms excerpts only. A steady
// 50/60 Hz mains hum has fewer than seven zero crossings per excerpt.
static int material_soft_pitch(const float*x,double rate,double start){
    float window[1920],purity=0;
    int crossings=0;
    for(int i=0;i<1920;i++){
        double pos=(start+i/48000.)*rate;
        int at=(int)pos;
        float a=live_clean(x[at]),b=live_clean(x[at+1]);
        window[i]=a+(b-a)*(float)(pos-at);
        if(i && (window[i]<0)!=(window[i-1]<0))crossings++;
    }
    return crossings>=7 && crossings<=120 && character_period(window,1920,960,&purity)>.82f;
}

// Input worker only. Measure the body of a note independently of its
// initial click and trailing silence. Return the end in source samples.
static int material_sustain_end(const float*x,int n,double rate){
    if(n<.395*rate)return 0;
    const int count=(int)lround(100.*n/rate);
    if(count<40 || count>100*MaterialSeconds)return 0;
    float energy[100*MaterialSeconds],body=0;
    double sum=0,power=0;
    int from=0;
    for(int i=0;i<count;i++){
        int to=i+1==count?n:(int)lround((i+1)*.01*rate);
        float e=0;
        for(int j=from;j<to;j++){
            float v=live_clean(x[j]);
            sum+=v;e+=v*v;
        }
        power+=e;
        energy[i]=e/(to-from);
        from=to;
        // Ignore isolated clicks unless the rest is >26 dB quieter.
        body=fmaxf(body,energy[i]/16);
        // Loudest 50 ms, dropping its single loudest 10 ms. This lets a
        // soft vowel follow a plosive without lowering the gate for drums.
        if(i>=4){
            float window=0,peak=0;
            for(int j=i-4;j<=i;j++){window+=energy[j];peak=fmaxf(peak,energy[j]);}
            body=fmaxf(body,(window-peak)*.25f);
        }
    }
    if(!body)return 0;

    int active=0,end=0;
    for(int i=0;i<count;i++){
        if(energy[i]>=body*.01f){active++;end=i+1;}
        else if(i-end>=4)break;  // Bridge a brief breath, never a long rest.
    }
    if(end<40 || active*6<end*5)return 0;
    if(sum*sum>.92*power*end*.01*rate)return 0;

    // A drum with reverb may remain above the gate for half a second.
    // Compare two 150 ms regions after the transient. Give tremolo a
    // chance to recover, but reject a falling tail or a low noise bed.
    float early=0,late=0;
    for(int i=5;i<20;i++)early+=fminf(body,energy[i]);
    for(int i=24;i<=36 && i+15<=end;i++){
        float window=0;
        for(int j=i;j<i+15;j++)window+=fminf(body,energy[j]);
        late=fmaxf(late,window);
    }
    if(late<.30f*early)return 0;
    if(late<.04f*15*body){
        // Never rescue a short hit, a fading tail or a steady noise bed.
        // Require half a second of even energy after the first 50 ms.
        if(end<60)return 0;
        float lo=10*body,hi=0;
        for(int i=5;i<55;i+=10){
            float block=0;
            for(int j=i;j<i+10;j++)block+=energy[j];
            lo=fminf(lo,block);hi=fmaxf(hi,block);
        }
        if(lo<.60f*hi || !material_soft_pitch(x,rate,.14) ||
           !material_soft_pitch(x,rate,.48))return 0;
    }
    int tail=(int)lround((end+2)*.01*rate);
    return tail<n?tail:n;
}
