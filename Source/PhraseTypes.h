#pragma once
// One transport cell, observed by the A/B dialogue at the following tick.
enum { BarSteps=FreeSteps, BinFrames=96, MaxBins=188, FillChoices=4 };
typedef struct {float peak,edge;} Bin;
typedef struct {Bin bin[MaxBins];int span;} Step;
typedef struct {int clip[3][FillChoices];float rank[3][FillChoices],power;int strong;} FillPalette;
typedef struct {
    Step observed;
    int sample,beats,unit,thin,thinAge;
    float prevL,prevR;
    int queued,stop,playing,blank,remaining,events,hits;
    int start,pattern,density,last;
    unsigned seed,preset;
    float balance;
    unsigned char hit[BarSteps],extra[BarSteps],accent[BarSteps];
} Phrase;
