// Glitch and Freeze are the two inputs to one Onward instrument.
// Only the keys and their status are independent. Presets are always shared.
#include "Freeze.h"
#include "Live.hpp"
#include <memory>
#include <algorithm>
#include <cmath>
#include <array>

namespace {
using Stereo=std::array<float,2>;
constexpr int rate=48000;
float peak(const Stereo& a) noexcept {return std::max(std::abs(a[0]),std::abs(a[1]));}
#include "Pedal.hpp"
}
struct Freeze {
    Pedal pedal;
    Freeze(){pedal.prepare();}
};
extern "C" {
Freeze* freeze_new(void){try{return new Freeze();}catch(...){return nullptr;}}
void freeze_free(Freeze* g){delete g;}
void freeze_reset(Freeze* g){if(g)g->pedal.prepare();}
void freeze_controls(Freeze* g,const int* controls){if(g)g->pedal.read(controls);}
void freeze_run(Freeze*g,float l,float r,int glitch,int freeze,int compare,int bpm10,float*a,float*b){
    *a=*b=0;
    if(!g)return;
    auto wet=g->pedal.process(l,r,glitch,freeze,compare,bpm10);
    if(!compare){*a=wet[0];*b=wet[1];}
}
float freeze_dry(Freeze*g){return g?g->pedal.dry:1.f;}
int cuts_stage(const Freeze*g){return g?g->pedal.stage(0):-1;}
int cuts_count(const Freeze*g){return g?g->pedal.taps:0;}
int freeze_stage(const Freeze*g){return g?g->pedal.stage(1):-1;}
int freeze_meter(const Freeze*g){return g?g->pedal.light():0;}
}
