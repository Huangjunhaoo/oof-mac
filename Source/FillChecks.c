// G through the actual stereo reader. Each lane has isolated transients.
#include "Sprout.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
enum { Max=18000, N=16 };
static float l[Max],r[Max],zero[Max],cell[Max],clean[N][Max];
enum Kit { Mixed, Silent, Bass, Detail };
static DSP*fixture(int step,int right,int tails,enum Kit kit){
    DSP*d=sprout_new();assert(d);
    int book[]={0,1025,(1<<24)|(7<<8)|21,(5<<8)|5};
    sprout_meter_book(d,book,4);
    unsigned s=17;
    for(int i=0;i<N;i++){
        for(int j=0;j<step;j++){
            s=s*1664525u+1013904223u;
            float noise=(int)s/2147483648.f;
            float hit=0;
            if(kit==Bass){
                if(i%4==0)hit=(i%8?.18f:.45f)*expf(-.00095f*j)*sinf(.008f*j+3*(1-expf(-.005f*j)));
            }else if(kit==Detail){
                float bright=.22f*noise+.12f*sinf((.16f+.06f*(i%4))*j);
                hit=bright*expf(-.002f*j)*(i%4?.85f:1.f);
            }else if(i==0 || i==8 || i==10)hit=.42f*expf(-.00094f*j)*sinf(.0095f*j+6*(1-expf(-.006f*j)));
            else if(i==4 || i==12)hit=expf(-.00125f*j)*(.28f*noise+.22f*sinf(.024f*j));
            else if(!(i%2))hit=.18f*noise*expf(-.003f*j);
            cell[j]=kit==Silent?0:hit;
        }
        assert(sprout_add(d,right?zero:cell,right?cell:zero,step,48000,0));
    }
    sprout_set(d,0,7200000/step);sprout_set(d,1,100);sprout_set(d,5,100);
    sprout_set(d,6,1);sprout_set(d,11,tails);sprout_set(d,12,N);sprout_set(d,31,N);
    sprout_prepare(d);sprout_reset(d);return d;
}
static DSP*lane(int step,int right,int tails,int silent){
    return fixture(step,right,tails,silent?Silent:Mixed);
}
static void render(DSP*d,int count,int block){
    for(int i=0;i<count;i+=block)sprout_run(d,count-i<block?count-i:block,l+i,r+i);
    for(int j=0;j<count;j++)assert(isfinite(l[j]) && isfinite(r[j]) && fabsf(l[j])<=.991f && fabsf(r[j])<=.991f);
}
static void advance(DSP*d,int n,int step){for(int i=0;i<n;i++)render(d,step,271);}
static float diff(float*a,float*b,int n){
    float peak=0;for(int j=0;j<n;j++)peak=fmaxf(peak,fabsf(a[j]-b[j]));return peak;
}
static void timing(int step){
    DSP*d=lane(step,0,0,0);
    for(int i=0;i<N;i++){render(d,step,173);memcpy(clean[i],l,step*sizeof(float));}
    for(int start=0;start<N;start++){
        sprout_reset(d);
        int entry=start>=12?start:(start+3)/4*4;
        int changed=0;
        for(int i=0;i<2*N;i++){
            if(i==start)sprout_set(d,28,1);
            render(d,step,317);
            int active=i>=entry && i<N;
            assert(sprout_get(d,29)==(active?2:i>=start && i<entry?1:0));
            if(active){
                assert(sprout_get(d,30)==N-i);
                changed+=diff(clean[i],l,step)>.001f;
                if(i==15)assert(sprout_get(d,32)>0 && sprout_get(d,33)==sprout_get(d,32));
            }else{
                int skip=i==N?96:0;
                assert(diff(clean[i%N]+skip,l+skip,step-skip)<.00001f);
            }
            assert(sprout_get(d,9)==i%N);
        }
        assert(changed);
    }
    sprout_reset(d);sprout_set(d,28,1);sprout_set(d,28,1);render(d,step,128);
    assert(!sprout_get(d,29) && !diff(l,clean[0],step));
    sprout_set(d,28,1);render(d,step,127);assert(sprout_get(d,29)==1);
    sprout_set(d,28,1);render(d,step,127);assert(!sprout_get(d,29));
    sprout_reset(d);render(d,288,96);sprout_set(d,28,1);
    render(d,step-288,121);render(d,step,171);assert(sprout_get(d,30)==15);
    sprout_set(d,28,1);advance(d,2,step);assert(sprout_get(d,29)==3);
    render(d,step,172);assert(!sprout_get(d,29));
    sprout_reset(d);sprout_set(d,28,1);render(d,step,217);sprout_set(d,13,1);render(d,step,217);
    assert(!sprout_get(d,29));sprout_free(d);
}
static void duo(void){
    int step=6000;
    DSP*a=lane(step,0,0,0),*b=lane(step,1,0,0);
    sprout_pair(a,b);sprout_meter(b,(1<<24)|(7<<8)|21,0);
    sprout_reset(a);advance(a,8,step);sprout_set(a,28,1);
    for(int i=8;i<16;i++){
        render(a,step,137);
        assert(sprout_get(a,29)==0 && sprout_get(a,9)==i);
        if(i==8){
            float peak=diff(l,zero,step),orig=diff(clean[i],zero,step);
            assert(sprout_get(a,10)==8 && peak>.45f*orig && peak<.70f*orig);
        }else if(i<14){
            assert(sprout_get(a,10)<0 && diff(l+step/2,zero,step/2)<.00001f);
        }else{
            assert(sprout_get(a,10)==i);
            assert(diff(l+864,clean[i]+864,step-864)<.00001f);
        }
        assert(sprout_get(b,29)==(i<14?2:0));
        if(i<14)assert(sprout_get(b,30)==14-i);
        if(i==8 || i==12)assert(sprout_get(b,10)>=0);
    }
    sprout_track_gain(b,0);sprout_reset(a);sprout_set(a,28,1);advance(a,1,step);
    assert(sprout_get(a,29)==2 && sprout_get(b,29)==0);
    sprout_track_gain(b,100);advance(a,1,step);
    assert(sprout_get(a,29)==2 && !sprout_get(b,29));
    sprout_set(a,RouteReply,RouteB);advance(a,1,step);
    assert(!sprout_get(a,29) && !sprout_get(b,29));
    sprout_pair(a,NULL);sprout_free(b);
    sprout_set(a,RouteReply,RouteBoth);
    sprout_meter_sequence(a,1|(2<<6)|(3<<12),0);
    sprout_reset(a);
    int sizes[]={16,14,20};
    for(int j=0;j<3;j++){
        int bar=sizes[j];advance(a,8,step);sprout_set(a,28,1);
        for(int i=8;i<bar;i++){render(a,step,181);assert(sprout_get(a,30)==bar-i && sprout_get(a,29)==2);}
    }
    advance(a,1,step);assert(!sprout_get(a,29));sprout_free(a);
}
static void backing(int code,int bar,int anchors,int tails){
    int step=6000;
    DSP*a=lane(step,0,tails,0),*b=lane(step,1,0,0);
    sprout_meter(a,code,0);sprout_pair(a,b);
    sprout_set(a,2,100);sprout_set(a,3,100);sprout_set(a,4,100);
    sprout_reset(a);sprout_set(a,28,1);
    for(int i=0;i<16;i++){
        render(a,step,203);
        assert(sprout_get(a,9)==i%bar && sprout_get(b,9)==i);
        assert(sprout_get(a,29)==0 && sprout_get(b,29)==2);
        int hit=(anchors>>(i%bar))&1;
        assert((sprout_get(a,10)>=0)==hit);
        if(hit)assert(diff(l,zero,step)>.01f);
        else assert(diff(l+step/2,zero,step/2)<.00001f);
    }
    render(a,step,157);
    assert(!sprout_get(b,29) && sprout_get(a,9)==16%bar && sprout_get(a,10)>=0);
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
}
// 92 BPM is fractional in frames. The B fill crosses a bar change on
// A, but neither the A wrap nor a callback boundary may launch a new fill.
static void crossing(void){
    const double step=7200000./920;
    DSP*a=lane(7826,0,0,0),*b=lane(7826,1,0,0);
    sprout_pair(a,b);
    sprout_meter_sequence(a,1|(2<<6),0);
    sprout_meter(b,(1<<24)|(6<<8)|9,0);
    for(int pass=0;pass<2;pass++){
        sprout_reset(a);
        for(int i=0;i<30;i++){
            if(i==12)sprout_set(a,28,1);
            int n=(int)ceil((i+1)*step)-(int)ceil(i*step);
            render(a,n,pass?512:97);
            assert(sprout_get(a,9)==(i<16?i:i-16) && sprout_get(b,9)==i%12);
            assert(sprout_get(a,29)==0 && sprout_get(b,29)==(i>=12 && i<24?2:0));
            if(i>=12 && i<24){
                assert((sprout_get(a,10)>=0)==(i==16 || i==20));
                assert(sprout_get(b,30)==24-i);
            }else assert(sprout_get(a,10)>=0);
            if(i>=12 && i<28){
                if(!pass)memcpy(clean[i-12],l,n*sizeof(float));
                else assert(!diff(clean[i-12],l,n));
            }
        }
    }
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    puts("PASS: 92 BPM, A 4/4 to 7/8 during B 6/8 fill, 97- and 512-frame callbacks");
}
static void switching(void){
    int step=6000;
    DSP*a=lane(step,0,0,0),*b=lane(step,1,0,0);
    sprout_pair(a,b);sprout_reset(a);
    // A stays intact during the wait. Press again to stop on B's beat.
    advance(a,2,step);sprout_set(a,28,1);
    for(int i=2;i<=8;i++){
        if(i==5)sprout_set(a,28,1);
        render(a,step,193);
        assert(sprout_get(b,29)==(i<4?1:i==4?2:i<8?3:0));
        assert(sprout_get(a,10)==(i>=4 && i<8?-1:i));
        if(i<4)assert(!diff(l,clean[i],step));
        if(i==8)assert(diff(l+864,clean[i]+864,step-864)<.00001f);
    }
    for(int mode=0;mode<5;mode++){
        sprout_set(a,RouteReply,RouteBoth);sprout_track_gain(b,100);
        sprout_set(a,FXReplyLevel,100);sprout_set(b,1,100);
        sprout_reset(a);sprout_set(a,28,1);advance(a,2,step);
        assert(sprout_get(b,29)==2 && sprout_get(a,10)<0);
        if(mode==0)sprout_set(a,RouteReply,RouteB);
        if(mode==1)sprout_set(a,RouteReply,RouteA);
        if(mode==2)sprout_track_gain(b,0);
        if(mode==3)sprout_set(b,1,0);
        if(mode==4)sprout_set(a,FXReplyLevel,0);
        render(a,step,155);
        assert(!sprout_get(a,29) && sprout_get(a,9)==2 && sprout_get(a,10)==2);
        assert(sprout_get(b,29)==(mode==0 || mode==4?2:0));
        assert(diff(l+864,clean[2]+864,step-864)<.00001f);
    }
    sprout_pair(a,NULL);sprout_free(b);sprout_free(a);
}
// Isolate each kit on its own output and swap their positions. Repeat
// with equal meters and with a 7/8 lead finishing before the 4/4 bass.
static void smart_duo(int bassOnA,int oddLead){
    enum { Step=6000 };
    static float ref[2][N+1][Step];
    DSP*a=fixture(Step,0,0,bassOnA?Bass:Detail);
    DSP*b=fixture(Step,1,0,bassOnA?Detail:Bass);
    DSP*detail=bassOnA?b:a;
    if(oddLead)sprout_meter(detail,(1<<24)|(7<<8)|21,0);
    else {sprout_set(a,6,0);sprout_set(b,6,0);}
    sprout_pair(a,b);sprout_reset(a);
    for(int i=0;i<=N;i++){
        render(a,Step,197);
        memcpy(ref[0][i],l,sizeof ref[0][i]);
        memcpy(ref[1][i],r,sizeof ref[1][i]);
    }
    for(int route=RouteA;route<=RouteBoth;route++){
        int smart=route==RouteBoth;
        DSP*lead=smart?detail:(route==RouteA?a:b);
        DSP*other=lead==a?b:a;
        int side=lead==b,shortBar=oddLead && lead==detail;
        int entry=shortBar?2:4,end=shortBar?14:16;
        float*solo=side?r:l,*back=side?l:r;
        sprout_set(a,RouteReply,route);sprout_reset(a);
        int changed=0;
        for(int i=0;i<=N;i++){
            if(i==1)sprout_set(a,28,1);
            // A fader move during the fill must never launch a second one.
            if(smart && i==6)sprout_track_gain(lead,8);
            if(smart && i==9)sprout_track_gain(lead,100);
            render(a,Step,side?509:97);
            int active=i>=entry && i<end;
            assert(sprout_get(lead,29)==(active?2:(i>=1 && i<entry?1:0)));
            assert(!sprout_get(other,29));
            if(active){
                assert(sprout_get(lead,30)==end-i);
                if(i<6 || i>=10)changed+=diff(solo,ref[side][i],Step)>.01f;
            }
            float*dry=ref[!side][i];
            if(i>=end)assert(diff(solo+864,ref[side][i]+864,Step-864)<.00001f);
            if(!smart || i<entry){
                // A fixed route never thins its partner, even if the
                // chosen fill is the sparse bass kit.
                assert(diff(back,dry,Step)<.00001f);
            }else if(active){
                if(i==8){
                    float original=diff(dry,zero,Step),heard=diff(back,zero,Step);
                    assert(heard>.01f && heard<original);
                }else{
                    if(i==4 || i==12)assert(diff(dry,zero,Step)>.01f);
                    assert(diff(back+Step/2,zero,Step/2)<.00001f);
                }
            }else assert(diff(back+864,dry+864,Step-864)<.00001f);
        }
        assert(changed && diff(ref[!side][N],zero,Step)>.01f);
    }
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
}
// A one-shot panned fully right is not a low drum just because the left
// channel is silent. Swap only the pan, leaving the two kits unchanged.
static void stereo_roles(void){
    for(int right=0;right<=1;right++){
        DSP*a=fixture(6000,right,1,Detail),*b=fixture(6000,!right,1,Mixed);
        sprout_pair(a,b);sprout_reset(a);
        sprout_set(a,28,1);render(a,6000,157);
        assert(sprout_get(a,29)==2 && !sprout_get(b,29));
        sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    }
}
static void cancel_turn(void){
    DSP*a=lane(6000,0,0,0),*b=lane(6000,1,0,0);
    sprout_pair(a,b);sprout_set(a,6,0);sprout_set(b,6,0);sprout_reset(a);
    advance(a,1,6000);
    sprout_set(a,28,1);advance(a,1,6000);
    assert(sprout_get(b,29)==1 && !sprout_get(a,29));
    sprout_set(a,28,1);advance(a,1,6000);
    assert(!sprout_get(b,29) && !sprout_get(a,29));
    sprout_set(a,28,1);advance(a,2,6000);
    assert(sprout_get(b,29)==2 && !sprout_get(a,29));
    advance(a,12,6000);
    assert(!sprout_get(a,29) && !sprout_get(b,29));
    // The first sixteenth has already finished. A must wait until beat 2.
    sprout_set(a,28,1);advance(a,1,6000);
    assert(sprout_get(a,29)==1 && !sprout_get(b,29));
    advance(a,3,6000);
    assert(sprout_get(a,29)==2 && !sprout_get(b,29));
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
}
static void trading(int locked){
    DSP*a=lane(6000,0,0,0),*b=lane(6000,1,0,0);
    sprout_pair(a,b);sprout_set(a,RouteReply,RouteBoth);
    sprout_set(a,6,locked);sprout_set(b,6,locked);sprout_reset(a);
    for(int bar=0;bar<3;bar++){
        if(bar!=1)sprout_set(a,28,1);
        for(int i=0;i<N;i++){
            render(a,6000,283);
            assert(sprout_get(a,29)==(bar==2 && !locked?2:0));
            assert(sprout_get(b,29)==(bar==0 || (bar==2 && locked)?2:0));
        }
    }
    sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
}
static void patterns(void){
    const int step=6000;
    DSP*d=lane(step,0,0,0);
    const char*path=getenv("OOF_FILL_PROBE");
    FILE*f=path?fopen(path,"wb"):NULL;
    int notes[5]={0};
    for(int mode=-1;mode<=4;mode++){
        for(int k=0;k<2;k++){
            sprout_reset(d);sprout_set(d,FXReplyShift,mode<0?0:mode);
            if(mode>=0)sprout_set(d,28,1);
            for(int i=0;i<N;i++){
                render(d,step,k?101:509);
                if(!k){
                    memcpy(clean[i],l,step*sizeof(float));
                    if(mode>=0 && sprout_get(d,10)>=0)notes[mode]|=1<<i;
                    if(f)for(int j=0;j<step;j++){int16_t x=l[j]*32000;fwrite(&x,sizeof x,1,f);}
                }else assert(!diff(clean[i],l,step));
            }
        }
    }
    if(f)fclose(f);
    for(int i=0;i<5;i++){
        printf("G %d: %04x\n",i,notes[i]);
        assert(!(notes[i]&0x8000));
        for(int j=0;j<i;j++)assert(notes[i]!=notes[j]);
    }
    sprout_reset(d);sprout_set(d,FXReplyDensity,25);sprout_set(d,28,1);advance(d,1,step);
    int sparse=sprout_get(d,32);
    sprout_set(d,FXReplyDensity,150);advance(d,1,step);assert(sprout_get(d,32)>sparse);
    sprout_free(d);
    d=lane(step,0,1,0);sprout_set(d,28,1);advance(d,16,step);
    assert(sprout_get(d,33)>0);advance(d,1,step);assert(!sprout_get(d,29));sprout_free(d);
    d=lane(step,0,0,1);sprout_set(d,28,1);advance(d,1,step);
    assert(sprout_get(d,29)<0 && !diff(zero,l,step));sprout_free(d);
}
// All five shapes used to collapse onto the same mask at 150%. Verify
// actual cell ownership at the saved high density, in both bar families.
static void dense_shapes(int signature,int size,int step){
    DSP*d=lane(step,0,0,0);
    sprout_meter(d,signature,0);sprout_set(d,FXReplyDensity,150);
    int mask[5]={0};
    for(int kind=0;kind<=4;kind++){
        sprout_reset(d);sprout_set(d,FXReplyShift,kind);sprout_set(d,28,1);
        for(int i=0;i<size;i++){
            render(d,step,157);
            if(sprout_get(d,10)>=0)mask[kind]|=1<<i;
            assert(sprout_get(d,29)==2);
        }
        assert((mask[kind]&1) && !(mask[kind]>>(size-1)));
        assert(__builtin_popcount(mask[kind])<=size-2);
        for(int j=0;j<kind;j++)assert(mask[kind]!=mask[j]);
        render(d,step,197);assert(!sprout_get(d,29) && sprout_get(d,9)==0);
    }
    sprout_free(d);
}
// A soft synthetic bass transient decays before the second hand. Check its
// delayed neighbour in PCM, not a flag. No 32nds above the tempo ceiling.
static void double_stroke(int step){
    DSP*d=lane(step,0,0,0);
    sprout_set(d,FXReplyShift,1);sprout_set(d,FXReplyDensity,25);
    sprout_set(d,28,1);render(d,step,173);
    memcpy(clean[0],l,step*sizeof(float));
    int source=sprout_get(d,10);
    sprout_reset(d);sprout_set(d,FXReplyDensity,150);
    sprout_set(d,28,1);render(d,step,173);
    assert(source==sprout_get(d,10));
    // Null the tail of the identical first drum at its measured gain.
    // A bass tone can still be strong at 31 ms even with no second hit.
    int mid=step/2;
    float scale=diff(l,zero,mid/2)/diff(clean[0],zero,mid/2);
    for(int j=0;j<step;j++)clean[0][j]*=scale;
    assert(diff(l,clean[0],mid/2)<.00001f);
    float peak=diff(l+mid,clean[0]+mid,step/4);
    if(step>=4200)assert(peak>.07f);
    else assert(peak<.00001f);
    advance(d,15,step);assert(sprout_get(d,30)==1);
    render(d,step,191);assert(sprout_get(d,29)==0 && sprout_get(d,10)==0);
    sprout_free(d);
}
int main(void){
    setbuf(stdout,NULL);
    dense_shapes((1<<24)|(6<<8)|9,12,7826);
    dense_shapes((1<<24)|(7<<8)|21,14,6545);
    dense_shapes(1025,16,6000);
    double_stroke(6000);double_stroke(3000);
    puts("PASS: five distinct full-density fills across 6/8, 7/8, 4/4, measured paired hand and fast-tempo guard");
    timing(12000);timing(4000);timing(6000);duo();switching();crossing();
    backing(1025,16,257,0);backing(1025,16,257,1);
    backing((1<<24)|(6<<8)|9,12,65,0);
    backing((1<<24)|(6<<8)|21,12,273,0);
    backing((1<<24)|(7<<8)|21,14,273,0);
    backing((1<<24)|(7<<8)|41,14,1089,0);
    puts("PASS: A accents in 4/4, 6/8 and 7/8, one-shots, B queue, cancel, re-route, mute and zero depth");
    for(int bassOnA=0;bassOnA<=1;bassOnA++)
        for(int odd=0;odd<=1;odd++)smart_duo(bassOnA,odd);
    puts("PASS: G follows either detailed kit, keeps bass anchors, locks through fader moves, ends on the lead's 4/4 or 7/8, and leaves fixed-route partners intact");
    stereo_roles();cancel_turn();
    puts("PASS: one-shot choice survives stereo pan, cancelled G does not use up a turn, early re-entry trades");
    trading(0);trading(1);
    puts("PASS: matched 4/4 kits trade B then A after an intervening bar, Q repeats B");
    patterns();
    puts("PASS: G press at all 16 positions, return, cancel, 60/120/180 BPM, one-shots, 7/8 vs 4/4, alternating bars, five patterns and callback invariance");
}
