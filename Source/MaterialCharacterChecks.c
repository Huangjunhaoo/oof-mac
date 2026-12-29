#include "MaterialCharacter.h"
#include <assert.h>
#include <stdint.h>
#include <stdio.h>

// Independent test signals in the 48 kHz domain used by live_copy.
enum { Frames=17280 };
static float signal[Frames],copy[Frames];
static const double tau=6.283185307179586;
static MaterialCharacter measure(const char*name,int n){
    MaterialCharacter c=material_character(signal,n);
    float t[]={c.burst,c.sustain,c.bass,c.noise,c.tonal};
    for(int i=0;i<5;i++)assert(t[i]>=0 && t[i]<=1);
    if(name)printf("  %-9s  burst %.2f   sustain %.2f   bass %.2f   noise %.2f   tonal %.2f\n",
                   name,c.burst,c.sustain,c.bass,c.noise,c.tonal);
    return c;
}
static void close_traits(MaterialCharacter a,MaterialCharacter b){
    assert(fabsf(a.burst-b.burst)<.02f && fabsf(a.sustain-b.sustain)<.02f);
    assert(fabsf(a.bass-b.bass)<.02f && fabsf(a.noise-b.noise)<.02f && fabsf(a.tonal-b.tonal)<.02f);
}
static void tone(double hz){
    for(int i=0;i<Frames;i++)signal[i]=.4f*sin(tau*hz*i/48000.);
}
int main(void){
    MaterialCharacter none={0};
    close_traits(measure(NULL,Frames),none);
    close_traits(material_character(NULL,Frames),none);
    for(int i=0;i<Frames;i++)signal[i]=.5f;
    close_traits(measure(NULL,Frames),none);
    uint32_t seed=173;
    for(int i=0;i<Frames;i++){
        seed=1664525u*seed+1013904223u;
        signal[i]=(float)(seed>>8)/16777216.f-.5f;
    }
    MaterialCharacter hiss=measure("noise",Frames);
    assert(hiss.noise>.9f && hiss.bass<.1f && hiss.tonal<.1f && hiss.sustain<.2f);
    MaterialCharacter burst=measure("burst",960);
    assert(burst.burst>.94f && !burst.sustain && burst.noise<.4f);
    float filtered=0;
    for(int i=0;i<Frames;i++){
        filtered+=.07f*(signal[i]-filtered);copy[i]=filtered;
    }
    MaterialCharacter breath=material_character(copy,Frames);
    assert(breath.noise>.68f && breath.sustain<.35f);
    for(int i=960;i<Frames;i++)signal[i]=0;
    close_traits(measure(NULL,Frames),burst);
    for(int i=0;i<Frames;i++){
        double p=tau*187*i/48000.;
        signal[i]=.23f*(sin(p)+.8*sin(2*p)+.52*sin(4*p)+.42*sin(9*p));
        copy[i]=-.07f*signal[i];
    }
    MaterialCharacter vowel=measure("vowel",Frames);
    assert(vowel.sustain>.78f && vowel.bass<.2f && vowel.noise<.2f && vowel.tonal>.35f);
    close_traits(material_character(copy,Frames),vowel);
    tone(73);
    MaterialCharacter low=measure("low",Frames);
    assert(low.bass>.95f && low.noise<.1f && low.sustain<.2f);
    assert(timbre_measure(signal,signal,Frames,1).low>.9f);
    for(int i=0;i<Frames;i++)signal[i]*=exp(-36.*i/48000.);
    MaterialCharacter thump=measure("thump",Frames);
    assert(thump.bass>.9f && thump.burst>.9f && thump.tonal<.4f);
    tone(445);
    MaterialCharacter note=measure("pitched",Frames);
    assert(note.tonal>.95f && note.bass<.1f && note.noise<.1f);
    tone(3420);
    note=measure("bright",Frames);
    assert(note.tonal>.85f && note.noise<.1f);
    float minimum[576];
    for(int i=0;i<576;i++)minimum[i]=signal[i];
    assert(material_character(minimum,576).burst>.99f);
    for(int n=0;n<610;n++)measure(NULL,n);
    for(int n=613;n<=Frames;n+=53)measure(NULL,n);
    puts("PASS: material character, gain and polarity, zero padding, silence, DC, 12–360 ms bounds");
}
