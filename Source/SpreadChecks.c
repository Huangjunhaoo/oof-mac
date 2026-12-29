// Public-API checks only. A 400 Hz calibration signal exposes pitch, stereo
// power and moving delays. No device, recording permissions or files.
#include "Sprout.h"
#include <assert.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <string.h>

enum { Notes=16,Step=6000,Bar=Notes*Step,Length=16000,Period=120 };
typedef struct { float l[Bar],r[Bar]; } Stereo;
static Stereo dry,wet;
static float signal[Length],l[2*Bar],r[2*Bar],take[2*Bar],saved[2*Bar];

static DSP*fixture(void){
    DSP*d=sprout_new();assert(d);
    float position[Notes],velocity[Notes],pulse[480];
    for(int i=0;i<480;i++)pulse[i]=.22f*(1.f-i/480.f);
    for(int i=0;i<Notes;i++){
        assert(sprout_add(d,pulse,pulse,480,48000,0));
        position[i]=i/(float)Notes;velocity[i]=.85f;
    }
    for(int i=0;i<Length;i++)signal[i]=.36f*sinf(6.28318530718f*(i%Period)/Period);
    sprout_set(d,0,1200);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,8,731);sprout_set(d,11,1);sprout_set(d,31,16);
    assert(sprout_phrase(d,1,Notes,position,velocity));
    sprout_prepare(d);
    sprout_material_style(d,0);sprout_material_mix(d,100,1);
    assert(sprout_material(d,signal,Length,48000,8));
    return d;
}
static void bounds(int n){
    for(int i=0;i<n;i++)assert(isfinite(l[i]) && isfinite(r[i]) && fabsf(l[i])<.991f && fabsf(r[i])<.991f);
}
static void render(DSP*d,int frames,int block){
    sprout_reset(d);
    for(int i=0;i<frames;i+=block)sprout_run(d,frames-i<block?frames-i:block,l+i,r+i);
    bounds(frames);
}
static void remember(Stereo*s){memcpy(s->l,l,sizeof s->l);memcpy(s->r,r,sizeof s->r);}
static void compare(const Stereo*s,int begin,int end){
    size_t bytes=(end-begin)*sizeof(float);
    assert(!memcmp(s->l+begin,l+begin,bytes) && !memcmp(s->r+begin,r+begin,bytes));
}
static double power(const float*a,int start,int n){
    double y=0;
    for(int i=start;i<start+n;i++)y+=a[i]*a[i];
    return y;
}
static double attack_pan(int j){
    // After the previous reader fades but before any parallel tap,
    // even a modulated hit has a mono attack with a measurable pan.
    int at=j*Step+198;
    double a=power(l,at,72),b=power(r,at,72);
    assert(a+b>.01 && a>=0 && b>=0);
    return (b-a)/(a+b);
}
// Effects overlap. Measure their audible contributions without forcing
// each hit into a single class. Remove the initial pan before measuring
// width, and compare full sine periods after the latest possible tap.
typedef struct {double pan,width,motion,power;} Stroke;
static Stroke inspect(int j){
    int at=j*Step;
    double pan=attack_pan(j),gl=sqrt(1-pan),gr=sqrt(1+pan);
    double width=0,total=0,motion=0,late=0,level=0;
    assert(fabs(pan)<=1);
    // At an endpoint the silent side cannot be unpanned. Check silence
    // directly and use the audible side for both motion estimates.
    if(gl==0 || gr==0)
        assert(power(gl==0?l:r,at+336,Step-Period-336)<1.e-10);
    for(int i=at+336;i<at+Step-Period;i++){
        double x=gl>0?l[i]/gl:r[i]/gr;
        double y=gr>0?r[i]/gr:x;
        width+=(x-y)*(x-y);
        total+=x*x+y*y;
        level+=l[i]*l[i]+r[i]*r[i];
        if(i>=at+4200){
            double next=gl>0?l[i+Period]/gl:r[i+Period]/gr;
            double dx=x-next,dy=y-(gr>0?r[i+Period]/gr:next);
            motion+=dx*dx+dy*dy;
            late+=x*x+y*y;
        }
    }
    assert(total>.01 && late>.01);
    double dryPower=2*power(dry.l,at+336,Step-Period-336);
    return (Stroke){pan,sqrt(width/(2*total)),sqrt(motion/late),level/dryPower};
}
static void shapes(DSP*d){
    sprout_material_spread(d,INT_MIN);
    render(d,Bar,229);compare(&dry,0,Bar);
    const int depth[]={10,40,70,100};
    enum { N=sizeof depth/sizeof depth[0] };
    double mean[N]={0},width[N]={0},motion[N]={0},level[N]={0};
    int total=0,left=0,right=0,purePan=0,centeredStereo=0,pannedStereo=0;
    for(int seed=738;seed>=731;seed--){
        sprout_set_performance(d,seed);
        double previous[Notes]={0};
        for(int i=0;i<N;i++){
            sprout_material_spread(d,depth[i]);
            render(d,Bar,137+57*i);
            assert(sprout_material_hits(d)==Notes && sprout_get(d,CookHits)==Notes);
            for(int j=1;j<Notes;j++){
                Stroke hit=inspect(j);
                // Raising the dial may add Pan but should never swap sides.
                assert(hit.pan*previous[j]>=-1e-6);
                previous[j]=hit.pan;
                mean[i]+=fabs(hit.pan);
                width[i]+=hit.width;
                motion[i]+=hit.motion;
                level[i]+=hit.power;
                if(!i)total++;
                if(i==N-1){
                    left+=hit.pan<-.10;right+=hit.pan>.10;
                    if(hit.width>.05 && hit.motion>.01){
                        centeredStereo+=fabs(hit.pan)<1e-5;
                        pannedStereo+=fabs(hit.pan)>.01;
                    }
                }
                if(fabs(hit.pan)>.01 && hit.width<1e-6 && hit.motion<1e-6){
                    // Pan alone must preserve shape and total stereo power.
                    double gl=sqrt(1-hit.pan),gr=sqrt(1+hit.pan);
                    for(int f=j*Step+336;f<(j+1)*Step;f++){
                        assert(fabs(l[f]-gl*dry.l[f])<1e-4 && fabs(r[f]-gr*dry.r[f])<1e-4);
                    }
                    purePan++;
                }
            }
        }
    }
    remember(&wet);
    for(int i=0;i<N;i++){
        printf("Spread %d: mean |pan| %.4f, stereo width %.4f, motion %.4f, power vs dry %.4f\n",
               depth[i],mean[i]/total,width[i]/total,motion[i]/total,level[i]/total);
        assert(level[i]>.5*total && level[i]<1.5*total);
        if(i)assert(mean[i]>mean[i-1] && width[i]>width[i-1] && motion[i]>motion[i-1]);
    }
    assert(left && right && purePan && centeredStereo && pannedStereo);
    assert(centeredStereo+pannedStereo>total/4);
    // Keep a restrained low end and an audible middle. These measurements
    // exclude the direct pan before checking the delayed stereo image.
    assert(mean[0]<.055*total && width[0]<.020*total);
    // Preserve the independent position and pitch of early Spread.
    // Fewer doubled attacks should leave room between notes, while
    // still opening the moving pair at medium and high settings.
    assert(mean[1]>.16*total && width[1]>.04*total && motion[1]>.03*total);
    assert(mean[2]>.30*total && width[2]>.10*total && motion[2]>.055*total);
    assert(mean[N-1]>.54*total && mean[N-1]<.65*total);
    assert(width[N-1]>.18*total && width[N-1]<.28*total && motion[N-1]>.09*total);
    for(int i=0;i<N;i++)assert(level[i]>.70*total && level[i]<1.10*total);
    puts("PASS: stronger pan, stereo movement and pitch motion across the dial, bounded gain and mono attacks");
    // Q repeats the complete choice of position and modulation even
    // with different render block sizes. Without Q the next lap changes.
    sprout_material_spread(d,INT_MAX);
    render(d,2*Bar,509);compare(&wet,0,Bar);
    size_t bytes=(Bar-Step)*sizeof(float);
    assert(!memcmp(l+Bar+Step,l+Step,bytes) && !memcmp(r+Bar+Step,r+Step,bytes));
    sprout_set(d,6,0);render(d,2*Bar,173);
    assert(memcmp(l+Bar+Step,l+Step,bytes) && memcmp(r+Bar+Step,r+Step,bytes));
    sprout_set(d,6,1);
    sprout_material_exclude(d,1);render(d,Bar,113);compare(&dry,0,Bar);
    sprout_material_exclude(d,2);render(d,Bar,317);compare(&wet,0,Bar);
    sprout_material_exclude(d,0);
    // A live change belongs to the next attack, never a sounding voice.
    sprout_reset(d);sprout_run(d,1533,l,r);
    sprout_material_spread(d,0);sprout_run(d,Bar-1533,l+1533,r+1533);
    compare(&wet,0,Step);compare(&dry,Step+256,Bar);
    puts("PASS: single Spread control, bypass, Q, slot mask and live edit");
}
static void routing(DSP*d){
    sprout_material_spread(d,100);
    sprout_material_mix(d,100,0);render(d,Bar,217);
    assert(sprout_copy(d,saved,Bar)==Bar);
    for(int i=0;i<Bar;i++)assert(l[i]==saved[2*i] && r[i]==saved[2*i+1]);
    sprout_material_mix(d,100,1);render(d,Bar,133);
    remember(&wet);
    sprout_reset(d);
    enum { Hold=3947 };
    float preview[Hold];
    DubPreview*raw=sprout_dub_preview(d,0,0);assert(raw);
    sprout_preview_mono(raw,preview,Hold);sprout_preview_free(raw);
    sprout_preview_publish(d,sprout_dub_preview(d,0,0));
    sprout_run(d,Hold,l,r);
    for(int i=192;i<Hold;i++)assert(l[i]==preview[i] && r[i]==preview[i]);
    sprout_preview_publish(d,NULL);
    sprout_run(d,Bar-Hold,l+Hold,r+Hold);
    compare(&wet,Hold+192,Bar);
    assert(sprout_copy(d,take,Bar)==Bar && !memcmp(saved,take,sizeof saved));
    sprout_dub_levels(d,0,100);
    render(d,Bar,283);
    assert(power(l,Step,Bar-Step)==0 && power(r,Step,Bar-Step)==0);
    sprout_dub_levels(d,100,100);
    sprout_material_mix(d,0,0);render(d,Bar,251);remember(&wet);
    sprout_material_spread(d,0);render(d,Bar,263);compare(&wet,0,Bar);
    sprout_material_mix(d,100,1);
}
static void release(DSP*d){
    // A flat probe makes a discontinuity at a release unambiguous. Locate
    // a subdivision in the dry output instead of hard-coding a seed's score.
    sprout_material_mix(d,100,0);sprout_material_variation(d,100);
    sprout_dub_clear(d);
    for(int i=0;i<Length;i++)signal[i]=.31f;
    int checked=0;
    for(int seed=731;seed<763 && checked<4;seed++){
        sprout_set_performance(d,seed);
        assert(sprout_material(d,signal,Length,48000,32));
        sprout_material_spread(d,0);render(d,Bar,253);remember(&dry);
        sprout_material_spread(d,100);render(d,Bar,179);
        int seam=0;
        for(int j=1;j<Notes && !seam;j++){
            for(int i=j*Step+1400;i<(j+1)*Step-300;i++){
                // Require a delayed contribution across the dry seam.
                if(!dry.l[i-1] && !dry.l[i] && dry.l[i-90]>.005f && dry.l[i+90]>.005f &&
                   l[i]+r[i]>.01f){seam=i;break;}
            }
        }
        if(!seam){sprout_dub_clear(d);continue;}
        int stop=seam-46;
        sprout_reset(d);sprout_run(d,stop,l,r);sprout_dub_undo(d);
        sprout_run(d,292,l+stop,r+stop);
        // Cancelled repeats must leave a smooth release in both channels.
        assert(l[seam+1]+r[seam+1]>.002f);
        for(int i=stop;i<stop+292;i++){
            assert(fabsf(l[i]-l[i-1])<.01f && fabsf(r[i]-r[i-1])<.01f);
            if(i>=stop+192)assert(!l[i] && !r[i]);
        }
        checked++;
    }
    assert(checked==4);
    sprout_material_mix(d,100,1);
    sprout_dub_clear(d);sprout_material_variation(d,0);
    assert(sprout_material(d,signal,576,48000,56));
    sprout_material_spread(d,100);
    render(d,Bar,179);
    assert(sprout_material_hits(d)==Notes);
    double tails=0,doubles=0;
    for(int i=Step;i<Bar;i++){
        assert(fabsf(l[i]-l[i-1])<.02f && fabsf(r[i]-r[i-1])<.02f);
        if(i%Step>=576+4096)assert(!l[i] && !r[i]);
        if(i%Step>780)tails+=l[i]*l[i]+r[i]*r[i];
        // The 12 ms input and every chorus tap have ended by 32 ms.
        // A delayed second performance should still be audible on some hits.
        if(i%Step>1536)doubles+=l[i]*l[i]+r[i]*r[i];
    }
    assert(tails>.01 && doubles>.001);
    puts("PASS: Spread releases across roll boundaries, 12 ms inputs, delayed tails and silence");
}
// Timbral weighting can change the combination. Bass should still
// have less average movement across the same sequence of seeds.
static void bass(DSP*d){
    double sum[2]={0};
    int n=0;
    sprout_material_mix(d,100,1);
    for(int k=0;k<2;k++){
        sprout_dub_clear(d);
        for(int j=0;j<Length;j++)signal[j]=.36f*sinf(6.2831853f*(k?73:400)*j/48000.f);
        assert(sprout_material(d,signal,Length,48000,72+8*k));
        sprout_material_spread(d,100);
        for(int seed=731;seed<737;seed++){
            sprout_set_performance(d,seed);
            render(d,Bar,239);
            for(int j=1;j<Notes;j++){
                sum[k]+=fabs(attack_pan(j));
                if(!k)n++;
            }
        }
    }
    assert(sum[1]>0 && sum[1]<.8*sum[0]);
    printf("PASS: mean absolute pan at 400 Hz %.4f and 73 Hz %.4f\n",sum[0]/n,sum[1]/n);
}
int main(void){
    DSP*d=fixture();
    render(d,Bar,257);remember(&dry);
    assert(power(l,0,Bar)>1 && !memcmp(l,r,sizeof dry.l));
    shapes(d);routing(d);
    sprout_material_variation(d,100);sprout_material_spread(d,100);
    render(d,Bar,271);assert(sprout_material_hits(d)==Notes);
    sprout_material_variation(d,0);sprout_material_spread(d,0);
    render(d,Bar,151);compare(&dry,0,Bar);
    release(d);
    sprout_dub_clear(d);sprout_material_mix(d,100,0);
    assert(sprout_dub_file(d,0,16,signal,Length,64,75));
    render(d,Bar,151);remember(&dry);
    sprout_material_spread(d,100);render(d,Bar,203);
    compare(&dry,0,Bar);assert(!sprout_material_hits(d));
    bass(d);
    sprout_free(d);
    puts("PASS: Spread stereo take, dry audition, solo restore, mute, variation and timed overdub isolation");
    return 0;
}
