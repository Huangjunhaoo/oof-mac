#pragma once

// C8 works on the current donor. C9 and C0 process the rendered dry
// audio downstream, leaving the underlying drum scheduler untouched.
enum { MorphFlam=7, MorphHalf=8, MorphScratch=9 };
static inline int morph_gesture(int style){
    return style==MorphFlam;
}
static inline int morph_protect(BarGrid grid,int index,int style){
    if(!morph_gesture(style))return style;
    int bar=grid.beats*grid.unit;
    // Keep the recorded opening, rests and group accents in place.
    int at=bar>0?index%bar:index;
    if(!at || grid_start(grid,index))return -1;
    return style;
}

// A free Cook take has 64 display positions, unrelated to note length.
static inline double morph_step_frames(const DSP*d){
    return d->freeFrames && !d->v[MeterActive]?SR*150./fmax(400,d->v[0]):d->stepFrames;
}

// Schedule the second hit at a tempo-locked distance. Leave the first
// reader in place so its pitch and original decay remain intact.
static int morph_perform(DSP*d,int style,int index,unsigned seed,Clip*c,double rate,
                         float gain,int offset,int space){
    if(style!=MorphFlam || space<480 || c->peak<=.0001f || !(rate>0))return 0;
    double step=morph_step_frames(d);
    int loop=!d->v[11],lead=0,front=0;
    double pos=0;
    if(loop){
        if(!c->audible || c->rise<0)return 0;
        double attack=c->rise*c->len;
        // A measured second transient is already a double. Don't copy
        // it or push it out of the cell. Skip sustained inter-hit tails.
        if(c->map.n && c->map.at[c->map.n-1]>attack+.004*SR*c->rate)return 0;
        lead=(int)lround(c->rise*step);
        // Keep 3 ms of the actual attack front, not the preceding decay.
        front=(int)fmin(lead,fmin(.003*SR,attack/rate));
        pos=fmax(0.,attack-front*rate);
    }
    int lag=(int)lround(fmax(.040*SR,fmin(.085*SR,step*.5)));
    if(space-lead-lag<480)return 0;
    int delay=lag+lead-front;
    int dur=(int)fmin((c->len-1-pos)/rate,space-delay);
    if(dur<48)return 0;
    float bass=loop?c->timbre.low:fmaxf(0,1.f-c->color*3.f);
    float level=(.90f+.07f*rnd(seed,742))*(1.f-.30f*bass);
    if(!(index%4))level*=.80f;
    Voice*v=d->voices+(d->head++%16);
    *v=(Voice){c,pos,rate,dur,0,offset+delay,dur/4<192?dur/4:192,gain*level};
    if(loop && v->delay+dur>d->rollLeft)d->rollLeft=v->delay+dur;
    return 0;
}
