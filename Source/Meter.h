#pragma once
// Meter data is independent of tempo. One transport step stays 1/16.
// Low and third bytes carry group starts, second byte the numerator.
static int sig_beats(int code){return (code>>8)&255;}
static int sig_mask(int code){return (code&255)|((code>>8)&0xff00);}
// Cut time shares a 16-step bar with 4/4 but has two half-note beats.
enum { CutTime=(1<<25)|(2<<8)|1 };
static int sig_unit(int code){return code==CutTime?8:(code & (1<<24))?2:4;}
static int valid_beats(int n){
    return (n>=3 && n<=9) || n==11 || n==13 || n==15;
}
static int valid_bar(int n){
    return (!(n%4) && valid_beats(n/4)) || (!(n%2) && n>=10 && valid_beats(n/2)) ? n:16;
}
static int checked_signature(int code){
    if(code==CutTime)return code;
    if(code<=0 || code>>25)return 0;
    int n=sig_beats(code),unit=sig_unit(code);
    if(!valid_beats(n) || (unit==2 && n<5))return 0;
    int mask=(sig_mask(code)|1)&((1<<n)-1);
    return (code&(1<<24))|(n<<8)|(mask&255)|((mask&0xff00)<<8);
}
// Set once before prepare. 6/8 and 3/4 share the same bar length but
// have different beat units. Preserve the recording without a group mask.
void sprout_source_unit(DSP*d,int unit){
    if(d && !d->sourceSteps && (unit==2 || unit==4 || unit==8))d->sourceUnit=unit;
}
// A value snapshot lets the UI project accents without touching the
// current phrase, which can be replaced on the audio thread.
typedef struct {int beats,unit,mask,cycle,offset;} BarGrid;
static BarGrid meter_grid(const DSP*d,int code){
    int sig=checked_signature(code),unit=sig_unit(sig);
    int bar=sig?sig_beats(sig)*unit:d->sourceBar;
    int bars=(d->sourceSteps+d->sourceBar-1)/d->sourceBar;
    int cycle=d->cookBars?d->cookBars*bar:
        (bar==d->sourceBar?d->sourceSteps:bars*bar);
    if(d->freeFrames){
        if(!sig)bar=cycle=FreeSteps;
        else{
            double quarters=(double)d->freeFrames*d->reference10/(SR*600.);
            cycle=bar*(quarters > 1.5*(bar/4.)?2:1);
        }
    }
    if(!sig && !d->freeFrames){
        if(d->sourceUnit && !(bar%d->sourceUnit))unit=d->sourceUnit;
        else if(bar%4)unit=2;
    }
    int mask=sig && sig!=CutTime && !(sig==(4<<8|1) && d->sourceBar==16)?sig_mask(sig):0;
    return (BarGrid){bar/unit,unit,mask,cycle,0};
}
static inline BarGrid playing_grid(const DSP*d){
    return (BarGrid){d->phrase.beats,d->phrase.unit,d->groupMask,d->v[12],d->sourceOffset+d->activeOrigin};
}
static void install_meter(DSP*d,int code){
    int sig=checked_signature(code);
    BarGrid grid=meter_grid(d,sig);
    int bar=grid.beats*grid.unit,cycle=grid.cycle;
    d->groupMask=grid.mask;
    d->phrase.beats=grid.beats;d->phrase.unit=grid.unit;
    d->v[31]=bar;d->v[12]=cycle;
    // At 40 BPM, cap a take at 24s (48s at half speed) on a bar line.
    int whole=cycle/bar,block=FreeSteps/bar;
    while(block>1 && whole%block)block--;
    d->captureSteps=cycle<=FreeSteps?cycle:block*bar;
    d->v[TakeSteps]=d->captureSteps;d->v[MeterActive]=sig;
}
// Single measures keep the existing signature. Publish an entire cycle
// in one store so that the audio thread never reads a half-edited list.
#define PatternFlag (UINT64_C(1)<<63)
static int is_pattern(uint64_t plan){return (plan&PatternFlag)!=0;}
static int meter_id(uint64_t plan,int pos){return (int)(plan>>(6*pos))&63;}
static int pattern_count(uint64_t plan){
    if(!is_pattern(plan))return 1;
    int n=0;
    while(n<8 && meter_id(plan,n))n++;
    return n;
}
int sprout_meter_count(DSP*d){return d?pattern_count(d->activePlan):1;}
int sprout_meter_pending(DSP*d){return d && d->pendingPlan!=d->activePlan;}
int sprout_meter_position(DSP*d){return d && is_pattern(d->activePlan)?d->patternIndex:-1;}
void sprout_meter_book(DSP*d,const int*codes,int count){
    if(!d || d->sourceSteps || !codes || count>64)return;
    for(int i=1;i<count;i++)d->meterBook[i]=checked_signature(codes[i]);
}
static void pattern_bar(DSP*d,uint64_t plan,int pos,int advance){
    int sig=d->meterBook[meter_id(plan,pos)];
    int length=sig_beats(sig)*sig_unit(sig);
    // A new meter changes the target grid, not the position in a
    // multi-measure donor recording. Advance one source measure each time.
    int bars=(d->sourceSteps+d->sourceBar-1)/d->sourceBar;
    int origin=advance?d->sourceOffset/d->sourceBar+1:pos;
    d->sourceOffset=bars>0?(origin%bars)*d->sourceBar:0;
    d->patternIndex=pos;
    d->phrase.beats=sig_beats(sig);d->phrase.unit=sig_unit(sig);
    d->groupMask=meter_grid(d,sig).mask;
    d->v[31]=length;d->v[12]=length;d->v[MeterActive]=sig;
    d->captureSteps=d->patternTake?d->patternTake:length;
    d->v[TakeSteps]=d->captureSteps;
}
static void install_plan(DSP*d,uint64_t plan,int pos){
    d->accent.slot=0;
    if(is_pattern(plan)){
        int total=0,n=pattern_count(plan);
        for(int i=0;i<n;i++){
            int sig=d->meterBook[meter_id(plan,i)];
            total+=sig_beats(sig)*sig_unit(sig);
        }
        d->patternTake=total<=FreeSteps?total:0;
        pattern_bar(d,plan,pos,0);
    }else{
        d->sourceOffset=0;d->patternIndex=0;
        install_meter(d,(int)plan);
    }
    d->activePlan=plan;
}
static void request_plan(DSP*d,uint64_t plan,int running){
    d->v[MeterRequest]=is_pattern(plan)?d->meterBook[meter_id(plan,0)]:(int)plan;
    d->pendingPlan=plan;
    if(!running && d->sourceSteps){
        if(plan!=d->activePlan)d->ready=-1;
        if(plan!=d->activePlan || is_pattern(plan))install_plan(d,plan,0);
    }
}
void sprout_meter(DSP*d,int signature,int running){
    if(d)request_plan(d,(uint64_t)checked_signature(signature),running);
}
void sprout_meter_sequence(DSP*d,uint64_t pattern,int running){
    if(!d || (pattern>>48))return;
    int n=pattern_count(pattern|PatternFlag);
    if(n<2 || (pattern>>(6*n)))return;
    for(int i=0;i<n;i++)if(!d->meterBook[meter_id(pattern,i)])return;
    request_plan(d,pattern|PatternFlag,running);
}
static inline int grid_start(BarGrid grid,int index){
    int unit=grid.unit;
    return grid.mask && !(index%unit) && (grid.mask&(1u<<((index/unit)%grid.beats)));
}
static int group_start(const DSP*d,int index){
    return grid_start(playing_grid(d),index);
}
// Keep consecutive stretches of the original, including the phrase ending.
// Long bars consume whole extra measures before picking up the final span.
// With a single source measure, wrapping never needs a negative index.
static int grid_index(const DSP*d,BarGrid grid,int i){
    int unit=grid.unit,bar=grid.beats*unit,src=d->sourceBar;
    if(src==bar || d->v[11])return (grid.offset+i)%d->count;
    int at=i%bar,cut=bar-unit,span=((bar+src-1)/src)*src;
    if(bar>src){
        cut=0;
        int last=bar-src;
        for(int j=1;j<grid.beats;j++){
            int edge=j*unit;
            if((grid.mask&(1<<j)) && (!cut || abs(edge-last)<abs(cut-last)))cut=edge;
        }
        if(!cut)cut=last;
    }else if(grid.mask>1){
        for(int j=grid.beats-1;j>0;j--)if(grid.mask&(1<<j)){cut=j*unit;break;}
    }
    int position=at+(at>=cut?span-bar:0);
    return (grid.offset+(i/bar)*src+position)%d->count;
}
// Apply a bounded gain to existing attacks. A late stroke can carry a
// group's weight when the grid edge itself is quiet. Silence stays silent.
static float grid_gain(const DSP*d,BarGrid grid,int index){
    if(!grid.mask)return 1;
    int unit=grid.unit,beat=(index/unit)%grid.beats,part=index%unit;
    if(!(grid.mask&(1<<beat)))return part==0?.74f:.68f;
    int lead=0;
    float strength=1;
    if(!d->v[11] && d->count){
        int base=index-part;
        const Clip*c=&d->s[grid_index(d,grid,base)];
        if(!c->audible || c->weight<.25f){
            for(int j=1;j<=unit/2;j++){
                const Clip*next=&d->s[grid_index(d,grid,base+j)];
                if(next->audible && next->rms>c->rms*1.7f){lead=j;break;}
            }
        }
        const Clip*hit=&d->s[grid_index(d,grid,base+lead)];
        strength=hit->audible ? 1+.16f*(1-hit->weight):1;
    }
    if(part==lead)return (beat==0?1.43f:1.23f)*strength;
    if(part<lead)return .97f;
    return part==lead+1 ? (beat==0?1.10f:1.01f):.87f;
}
static int recorded_index(const DSP*d,int i){
    return grid_index(d,playing_grid(d),i);
}
static float group_gain(const DSP*d,int index){
    return grid_gain(d,playing_grid(d),index);
}
// Free-running external envelopes retain their own phase. A style follows
// the local measure. Keep the opening, reuse the middle for long meters
// and land the pickup at the end of every short or long bar. Never stretch
// an eighth or move an actual step just to fit a differently sized meter.
static int profile_index(const Profile*f,BarGrid grid,int index,unsigned origin,unsigned measure){
    int n=f->period,bar=grid.beats*grid.unit;
    if(!n || bar<=0)return (int)((origin+(unsigned)index)%(unsigned)f->n);
    int at=index%bar,tail=grid.unit==2?2:4;
    if(at>=bar-tail)at=n-(bar-at);
    else if(at>=n-tail){
        // In 5/8 repeat the whole short body instead of one pair.
        int head=n-tail>=8 ? 4:0;
        at=head+(at-head)%(n-tail-head);
    }
    return n*(int)(measure%4)+at;
}
static int groove_index(const DSP*d,int index,const Profile*f){
    unsigned origin=d->idx-1u-(unsigned)d->v[9];
    return profile_index(f,playing_grid(d),index,origin,d->styleMeasure);
}
static float accent_limit(float g,float meter){
    // Preserve a group lead, including one displaced onto a late attack.
    // A secondary beat cannot overtake a lead through gain alone.
    if(meter>1.19f)return fminf(1.32f,fmaxf(.86f,g));
    if(meter<.80f)return fminf(1.32f,fmaxf(.42f,g));
    return fminf(1.46f,fmaxf(.44f,g));
}
static float groove_weight(const DSP*d,int index,const Profile*feel){
    float g=feel->gain[groove_index(d,index,feel)];
    return g>0 ? accent_limit(g,group_gain(d,index)):1;
}
// Measure the original performance only once, on the loader thread.
// Expand its existing dynamics about an energy-matched reference. Neither
// room noise nor silence participates in the reference or gets amplified.
static void prepare_source_accent(DSP*d){
    double energy=0,expanded=0;
    float*natural=d->accent.natural;
    d->accent.slot=0;
    for(int i=0;i<d->count;i++){
        const Clip*c=d->s+i;
        natural[i]=1;
        if(i>=d->cookCount && !c->audible)continue;
        double v=i<d->cookCount ? .16+.84*d->velocity[i]:c->rms;
        natural[i]=(float)pow(v,.72);
        energy+=v*v;expanded+=v*v*natural[i]*natural[i];
    }
    if(expanded>0){
        float trim=(float)sqrt(energy/expanded);
        for(int i=0;i<d->count;i++)if(i<d->cookCount || d->s[i].audible)
            natural[i]=accent_limit(natural[i]*trim,1);
    }
}
// A bounded, allocation-free pass at the start of each audible bar. Use
// only measured template points on audible slices for loudness matching.
// If a sparse loop only touches identical template velocities, recover
// contrast from the recording itself, without moving or creating any hit.
static void bar_accents(const DSP*d,BarGrid grid,int start,int count,unsigned origin,unsigned measure,
                        const Profile*feel,float*level){
    float energy[BarSteps]={0},meter[BarSteps],local[BarSteps];
    double total=0,sum=0,squares=0;
    for(int i=0;i<count;i++){
        int j=start+i,src=grid_index(d,grid,j);
        const Clip*c=&d->s[src];
        int cell=profile_index(feel,grid,j,origin,measure);
        float g=feel->gain[cell];
        level[i]=1;
        if(!c->audible || g==0)continue;
        if(feel->period){
            // Weight the measured spectrum of this slice, not a fixed
            // A = bass / B = hat assignment. Back off on diffuse decays.
            Timbre t=c->timbre;
            float color=(t.high-t.low)*t.confidence;
            g*=1.f+feel->tint[cell]*color;
            if(!c->map.n && c->rise<0 && t.focus<.065f)g=1.f+.38f*(g-1.f);
        }
        meter[i]=grid_gain(d,grid,j);
        local[i]=d->accent.natural[src];
        float amp=c->rms*meter[i];
        energy[i]=amp*amp;
        level[i]=g;
        total+=energy[i];sum+=energy[i]*g;squares+=energy[i]*g*g;
    }
    if(total>0){
        double mean=sum/total;
        double sd=sqrt(fmax(0,squares/total-mean*mean));
        float fallback=(float)fmax(0,1-sd/(.21*mean));
        double shaped=0;
        for(int i=0;i<count;i++)if(energy[i]>0){
            level[i]*=1+fallback*(local[i]-1);
            shaped+=energy[i]*level[i]*level[i];
        }
        float trim=(float)sqrt(total/shaped);
        for(int i=0;i<count;i++)if(energy[i]>0)
            level[i]=accent_limit(level[i]*trim,meter[i]);
    }
}
static float loop_accent(DSP*d,int index,int slot,const Profile*feel){
    int bar=d->phrase.unit*d->phrase.beats,at=index%bar;
    Accent*a=&d->accent;
    if(at && a->slot==slot)return a->level[at];
    a->slot=slot;
    BarGrid grid=playing_grid(d);
    int start=index-at,count=grid.cycle-start;
    if(count>bar)count=bar;
    bar_accents(d,grid,start,count,d->idx-1u-(unsigned)d->v[9],d->styleMeasure,feel,a->level);
    return a->level[at];
}
