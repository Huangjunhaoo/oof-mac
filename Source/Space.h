#pragma once
#include <math.h>
#include <stdint.h>
#include "Room.h"
#include "PerformanceSpace.h"

// Stereo late field. No internal excitation. Static storage lives in the DSP
// instance, so a throw requires no allocation or lock on the render thread.
typedef struct {
    float predelay[2][4096],diffuser[2][4][1024],tank[8][8192];
    float dc[2],high[8],low[8],width,send;
    unsigned cursor;
    float held,filter[2];
    uint32_t phase[8];
    float meter;
    int hold,live,pressed;
    float history[2][1024];
    unsigned writer,sourceFrames;
    Room* room;
    DColorRack color;
    float level,distance,tilt;
    unsigned mask,instant;
    DVoice voice[DCount-1];
    DColorHistory wet;
} Space;
// Invalidate only the pre-trigger ring. The room keeps ringing.
static inline void space_repatch(Space*s){
    s->sourceFrames=0;
    s->hold=s->pressed=0;
    s->send=0;
    for(unsigned bits=s->mask;bits;bits&=bits-1){
        DVoice*v=s->voice+__builtin_ctz(bits);
        v->hold=v->pressed=0;v->send=0;
    }
}
static inline void space_reset(Space*s){
    Room*room=s->room;
    for(unsigned bits=s->mask;bits;bits&=bits-1)d_clear(s->voice+__builtin_ctz(bits));
    memset(s,0,offsetof(Space,voice));
    s->room=room;room_reset(room);
}
static inline float diffuse(float*buf,unsigned i,unsigned width,float x,float g){
    float delayed=buf[(i-width)&1023];
    float y=delayed-g*x;
    buf[i&1023]=x+g*y;
    return y;
}
static inline float inlet(Space*s,unsigned ch,float in){
    static const int delays[2][4]={{163,293,541,887},{181,337,479,983}};
    unsigned k=s->cursor;
    // High-pass only the room send. Long tails leave the low drum clear.
    s->dc[ch]+=.0211f*(in-s->dc[ch]);
    s->predelay[ch][k&4095]=in-s->dc[ch];
    float v=s->predelay[ch][(k-2549)&4095];
    for(int j=0;j<4;j++)v=diffuse(s->diffuser[ch][j],k,delays[ch][j],v,j%2 ? -.64f:.71f);
    return v;
}
static inline float drifting(Space*s,int j){
    // Each delay wanders only a few frames over several seconds.
    static const int length[8]={1789,2113,2539,2837,3229,3671,4111,4643};
    static const uint32_t rate[8]={16377,21415,11631,27309,14655,18891,25236,12738};
    s->phase[j]+=rate[j];
    uint32_t u=s->phase[j]+0x9e3779b9u*(unsigned)j;
    float v=(float)(u>>8)*(1.f/8388608.f)-1.f;
    float drift=7.f+25.f*v*(1.f-fabsf(v));
    int shift=(int)drift;
    unsigned k=s->cursor-length[j]-shift;
    const float *ring=s->tank[j];
    float a=ring[k&8191];
    return a+(drift-shift)*(ring[(k-1)&8191]-a);
}
// The room has its own input gate, history and decay. The short buffer
// catches a transient just before the press without ever reading the echo.
static inline void space_classic(Space*s,int pressed,float inL,float inR,float*outL,float*outR,float open,float distance,float tilt){
    if(pressed && !s->pressed)s->hold=11520;
    if(pressed && s->hold<1024)s->hold=1024;
    s->pressed=pressed;
    int feed=pressed||s->hold>0;
    if(s->hold>0)s->hold--;
    if(feed)s->live=12*48000;
    if(!s->live)return;
    if(pressed){
        if(s->held<129600)s->held=fminf(129600.f,s->held+open);
    }else s->held=0;
    // Even a tap excites a complete room. A hold progressively increases
    // the distant part of the send while the existing tail rings freely.
    float pos=fmaxf(0.f,((float)s->held-14400.f)/115200.f);
    float bloom=pos*pos*(3.f-2.f*pos);
    s->width=fmaxf(bloom,s->width*.999976f);
    s->send+=((float)feed-s->send)*(feed?.0050f:.00049f);
    if(!feed && s->send<1e-6f)s->send=0;
    if(s->room){
        float closeSend=s->send*(.60f-.32f*s->width);
        float farSend=s->send*(.69f+1.43f*s->width);
        closeSend*=1.f-distance;farSend*=1.f+distance;
        room_process(s->room,inL,inR,closeSend,farSend,outL,outR);
    }else{
        // Portable fallback. Vary the send instead of turning up a stored tail.
        float send=s->send*(.34f+.66f*s->width);
        float a=inlet(s,0,send*inL),b=inlet(s,1,send*inR);
        float field[8];
        static const float loss[8]={.0291f,.0343f,.0410f,.0457f,.0518f,.0586f,.0654f,.0736f};
        float aperture=fminf(1.2f,fmaxf(0.f,s->width+distance));
        float damping=.355f-.075f*aperture;
        for(int j=0;j<8;j++){
            float v=drifting(s,j);
            s->high[j]+=damping*(v-s->high[j]);
            s->low[j]+=.006f*(s->high[j]-s->low[j]);
            field[j]=(s->high[j]-.38f*s->low[j])*(1.f-loss[j]*(1.32f-.46f*aperture));
        }
        // An orthogonal feedback matrix mixes dissimilar lines without
        // building energy. Separate projections keep the late image diffuse.
        float l=(field[0]-field[1]+field[2]+field[3]-field[4]+field[5]-field[6]-field[7])*.35355339f;
        float r=(field[0]+field[1]-field[2]+field[3]+field[4]-field[5]-field[6]-field[7])*.35355339f;
        for(int stride=1;stride<8;stride*=2){
            for(int k=0;k<8;k+=stride*2)for(int j=k;j<k+stride;j++){
                float p=field[j],q=field[j+stride];
                field[j]=p+q;field[j+stride]=p-q;
            }
        }
        const float inject[8]={a,b,-a,b,b,-a,-b,-a};
        for(int j=0;j<8;j++)s->tank[j][s->cursor&8191]=.35355339f*field[j]+.5f*inject[j];
        s->cursor++;
        float centre=(l+r)*.5f,side=(l-r)*(.24f+.32f*aperture);
        float gain=1.68f*(1.f+.55f*distance);
        *outL=gain*(centre+side);*outR=gain*(centre-side);
    }
    float fade=fminf(1.f,(--s->live)/2400.f);
    *outL=fx_lean(*outL,s->filter,tilt)*fade;
    *outR=fx_lean(*outR,s->filter+1,tilt)*fade;
    if(!s->live){
        s->width=s->send=s->filter[0]=s->filter[1]=0;
        room_reset(s->room);
    }
}

static inline void space_process(Space*s,int pressed,float l,float r,float*outL,float*outR,
                                 SpacePatch patch,int bpm10,float open,float distance,float tilt,float level){
    unsigned w=s->writer++&1023;
    float inL=s->history[0][w],inR=s->history[1][w];
    if(s->sourceFrames<1024){s->sourceFrames++;inL=inR=0;}
    s->history[0][w]=l;s->history[1][w]=r;
    *outL=*outR=0;
    s->instant=pressed && patch.model;
    if(s->instant){
        s->mask|=1u<<(patch.model-1);
        s->hold=0;
    }
    if(s->live || (pressed && !patch.model)){
        if(!patch.model){
            s->distance=distance;s->tilt=tilt;s->level=level;
            d_select(&s->color,patch.colorType,patch.color,s->live);
        }
        space_classic(s,pressed && !patch.model,inL,inR,outL,outR,open,s->distance,s->tilt);
        d_color(&s->color,s->wet,DClassic,NULL,s->width,bpm10,outL,outR);
        if(!s->live)s->color=(DColorRack){0};
        *outL*=s->level;*outR*=s->level;
    }
    for(unsigned bits=s->mask;bits;bits&=bits-1){
        int i=__builtin_ctz(bits);
        DVoice*v=s->voice+i;
        d_perform(v,i+1,pressed,inL,inR,patch,bpm10,outL,outR);
        if(!v->live){
            d_clear(v);
            s->mask&=~(1u<<i);
        }
    }
    s->meter=fmaxf(fmaxf(fabsf(*outL),fabsf(*outR)),s->meter*.99982f);
    if(!s->mask && !s->live)s->meter=0;
}
