#pragma once
// One pair of linked stereo readers. A grid edge fixes the time of the
// next stroke. Inside that interval each reader runs at the chosen pitch.
// A short waveform match joins the tails between the two fixed edges.
// No allocations, files, look-ahead across a cut, or growing audio buffer.
enum { MaxAttacks=8 };
typedef struct {float period,attack,decay;} WarpBody;
typedef struct {int n,at[MaxAttacks];WarpBody body[MaxAttacks+1];} AttackMap;
// Loader only. Test a candidate period on both channels, both locally
// and halfway along the sustain. A snare, a pitch sweep or a room tail
// without a stable pitch should use the ordinary waveform search.
static float warp_coherence(const float*l,const float*r,int n,float lag){
    int k=(int)lag,limit=n-k-1;
    if(limit<96)return 0;
    float u=lag-k,xy=0,xx=1e-12f,yy=1e-12f;
    for(int j=0;j<96;j++){
        int i=j*limit/96;
        float a=l[i+k]+u*(l[i+k+1]-l[i+k]),b=r[i+k]+u*(r[i+k+1]-r[i+k]);
        xx+=l[i]*l[i]+r[i]*r[i];yy+=a*a+b*b;xy+=a*l[i]+b*r[i];
    }
    return xy/sqrtf(xx*yy);
}
static WarpBody warp_body(const float*l,const float*r,int n){
    WarpBody body={0};
    if(n<480)return body;
    int head=n/4<1200?n/4:1200;
    float peak=0,left=0,right=0,energy[3]={0};
    int third=(n-head)/3;
    for(int i=0;i<head;i++)peak=fmaxf(peak,l[i]*l[i]+r[i]*r[i]);
    for(int i=head;i<n;i++){
        float a=l[i]*l[i],b=r[i]*r[i];
        left+=a;right+=b;
        energy[i<head+third?0:i<head+2*third?1:2]+=a+b;
    }
    float bed=(left+right)/(n-head);
    body.attack=fminf(1,fmaxf(0,(peak-2.5f*bed)/(6*bed+1e-10f)));
    if(bed<1e-10f)return body;
    // A consistently falling envelope is a decay. Leave swells, silence
    // and changing dynamics alone, especially in a multi-stroke recording.
    if(energy[2]>1e-9f && energy[0]>1.25f*energy[1] && energy[1]>1.25f*energy[2]){
        float first=logf(energy[0]/energy[1]),last=logf(energy[1]/energy[2]);
        if(fabsf(first-last)<.35f+.18f*(first+last))
            body.decay=fminf(6.f/n,(first+last)/(4*third));
    }
    const float*x=left>=right?l:r;
    int cycles=0;
    double first=0,last=0;
    for(int i=head+1;i<n;i++)if(x[i-1]<=0 && x[i]>0){
        last=i-x[i]/(x[i]-x[i-1]);
        if(!cycles)first=last;
        cycles++;
    }
    if(cycles<3)return body;
    float period=(last-first)/(cycles-1);
    if(period<12 || period>1920)return body;
    float far=period*roundf(.5f*(n-head)/period);
    if(warp_coherence(l+head,r+head,n-head,period)>.90f &&
       warp_coherence(l+head,r+head,n-head,far)>.86f)body.period=period;
    return body;
}
// Source analysis happens once, away from the audio device. A 1 ms peak
// and first difference separate percussive rises from ordinary sustain.
static AttackMap analyze_attacks(const float*l,const float*r,int n,float peak){
    AttackMap m={0};
    if(n<1500 || peak<1e-5f)return m;
    float a=l[0],b=r[0],slow=0,top=0,prev=0;
    int last=-1600;
    for(int i=0;i<n && m.n<MaxAttacks;i+=48){
        float level=0,edge=0;
        for(int j=i;j<n && j<i+48;j++){
            level=fmaxf(level,fmaxf(fabsf(l[j]),fabsf(r[j])));
            edge=fmaxf(edge,fmaxf(fabsf(l[j]-a),fabsf(r[j]-b)));
            a=l[j];b=r[j];
        }
        float v=level+1.65f*edge;
        if(i-last>=1344 && v>.10f*peak && v>slow*1.75f &&
           (v>top*1.29f || v>prev*2.35f)){
            if(i>=960 && i<n-480)m.at[m.n++]=i-48;
            last=i;
        }
        slow+=.085f*(v-slow);prev=v;top=fmaxf(v,top*.963f);
    }
    for(int i=0;i<=m.n;i++){
        int first=i?m.at[i-1]:0,last=i<m.n?m.at[i]:n;
        m.body[i]=warp_body(l+first,r+first,last-first);
    }
    return m;
}
typedef struct {
    int active,regions,region,source[MaxAttacks+2],dest[MaxAttacks+2];
    int next,swap,fade,joins,number,head,fadeDelay,fadeLength;
    double rate,old,pos,delta,spacing;
    float lift;
    const AttackMap *adaptive;
    double period,cycles,decay,slope,mult,level,oldLevel;
    int envStart,envEnd;
} Warp;
// Adjacent attacks define independent time anchors. Do not stretch their
// edges across one another. Regions shorter than a usable crossfade are
// folded into the preceding region. A neutral step is still a direct read.
static void warp_begin(Warp*w,int frames,int span,double rate,const AttackMap*map) {
    if(span<16 || rate<=0 || fabs(frames-rate*span)<=1.1)return;
    if(fmin(span,frames/rate)<120)return;
    w->active=1;w->rate=rate;
    int k=0;
    if(map)for(int i=0;i<map->n;i++){
        int a=map->at[i],b=(int)lround((double)a*span/frames);
        if(fmin((a-w->source[k])/rate,b-w->dest[k])<480 ||
           fmin((frames-a)/rate,span-b)<384)continue;
        w->source[++k]=a;w->dest[k]=b;
    }
    w->source[++k]=frames;w->dest[k]=span;w->regions=k;
}
static inline int splice_time(const Warp*w,int i){
    double t=w->head+(i-.5)*w->spacing-w->fade*.5;
    if(w->delta>0)t+=i*w->delta;
    return w->dest[w->region]+(int)lround(t);
}
// With one correction, moving a read head would move the next attack.
// Move the overlap in time instead. Keep both endpoints fixed and prefer
// a quiet place where the two stereo waveforms already agree.
static int quiet_window(const Warp*w,int j,const float*l,const float*r,int n,int reverse){
    int centre=w->next-w->dest[j];
    int length=w->source[j+1]-w->source[j];
    int first=w->head+(int)ceil(fmax(0.,w->delta));
    int last=(int)floor(fmin(length/w->rate,w->dest[j+1]-w->dest[j]))-w->fade-2;
    int reach=(int)fmin(1296,.42*w->spacing);
    first=first>centre-reach?first:centre-reach;
    last=last<centre+reach?last:centre+reach;
    if(last<=first || !reach)return w->next;
    int best=centre;
    float cost=1e30f;
    for(int pass=-1;pass<=18;pass++){
        int t=pass<0?centre:first+(last-first)*pass/18;
        if(t<first||t>last)continue;
        double x=w->source[j]+t*w->rate,y=x-w->delta*w->rate;
        float error=0,energy=0;
        for(int k=0;k<20;k++){
            double d=(k+.5)*w->fade*w->rate/20.;
            int a=(int)(x+d),b=(int)(y+d);
            if(a<0||a>=n||b<0||b>=n){error=1e28f;break;}
            if(reverse){a=n-1-a;b=n-1-b;}
            float dl=l[a]-l[b],dr=r[a]-r[b];
            error+=dl*dl+dr*dr;
            energy+=l[a]*l[a]+r[a]*r[a]+l[b]*l[b]+r[b]*r[b];
        }
        float distance=(t-centre)/(float)reach;
        float score=(error+.24f*energy+1.e-8f)*(1.f+.68f*distance*distance);
        if(score<cost){cost=score;best=t;}
    }
    return w->dest[j]+best;
}
static inline void start_region(Warp*w,int j,const float*l,const float*r,int n,int reverse){
    w->region=j;w->number=0;w->pos=w->source[j];
    double in=(w->source[j+1]-w->source[j])/w->rate;
    double out=w->dest[j+1]-w->dest[j],shorter=fmin(in,out);
    // Preserve the leading 30 ms where possible. Place fewer, longer
    // overlaps in the body for small changes, more for extreme stretches.
    w->head=(int)fmin(1440,shorter*.36);
    w->period=w->decay=0;
    if(w->adaptive){
        const AttackMap*m=w->adaptive;
        int k=0;
        while(k<m->n && m->at[k]<=w->source[j])k++;
        WarpBody body=m->body[k];
        // Do not infer a single period across attacks that were too close
        // together to be scheduled as separate regions.
        if((k<m->n?m->at[k]:n)==w->source[j+1]){
            w->period=body.period;
            w->decay=body.decay;
        }
        w->head=(int)fmin(720+1200*body.attack,shorter*(.20+.31*body.attack));
    }
    double width=shorter-w->head-fmin(540,.13*shorter);
    w->joins=(int)fmax(1,fmin(22,ceil(fabs(out-in)/fmin(1632,.52*width))));
    w->delta=(out-in)/w->joins;
    if(w->period)w->cycles=round((out-in)*w->rate/w->period);
    // On a backwards jump the old reader must still have an entire
    // overlap available. Reserve this much now, before placing the
    // splices, instead of pinning the last few readers to the same lag.
    if(w->adaptive && w->delta>0 && w->joins>1 && w->delta<.85*width)width-=w->delta;
    w->spacing=width/w->joins;
    w->fade=(int)fmax(4,fmin(672,.64*w->spacing));
    if(w->delta>0)w->fade=(int)fmin(672,.67*(w->spacing+w->delta));
    w->fade=(int)fmin(w->fade,.76*w->spacing);
    if(w->joins==1 && w->delta>0)
        w->fade=(int)fmin(w->fade,floor(in-w->head-w->delta-4));
    w->fadeDelay=0;w->fadeLength=w->fade;
    w->swap=-w->fade;w->next=splice_time(w,1);
    if(w->joins==1)w->next=quiet_window(w,j,l,r,n,reverse);
    // Only reshape a measured decay over a plausible stretch range.
    // The first and last samples keep their native levels. On fast
    // decays, move the start later so the outgoing reader need not hit
    // the gain ceiling before the first overlap ends.
    if(w->decay && out>6*in)w->decay=0;
    if(w->decay){
        w->envStart=w->dest[j]+(int)fmin(960,w->head);
        w->envEnd=w->dest[j+1]-(int)fmin(384,.13*shorter);
        double gain=w->decay*w->rate*(out-in);
        if(gain>log(1.85)){
            double k=log(1.85)/gain;
            double need=(w->next+w->fade-k*w->envEnd)/(1-k);
            w->envStart=(int)fmax(w->envStart,fmin(w->next,ceil(need)));
        }
        w->slope=gain/(w->envEnd-w->envStart);
        w->level=1;w->mult=exp(w->slope);
    }
}
// Match both channels at one common position. Restrict the search to a few
// milliseconds. A slight penalty favours the centre when several lags tie.
static double warp_align(const float *l,const float *r,int n,int reverse,
                         double old,double wanted,double lo,double hi,double rate,int fade,float*lift) {
    *lift=0;
    const int centre=(int)wanted;
    int radius=(int)fmin(285*rate, (hi-lo)*.5);
    if(old<0 || old+(fade+1)*rate>=n-1)return wanted;
    int offsets[24];
    float a[24],b[24],power=.00000001f;
    for(int k=0;k<24;k++){
        int j=(int)((k+.5)*fade*rate/24);
        int at=(int)old+j;
        if(reverse)at=n-1-at;
        offsets[k]=j;a[k]=l[at];b[k]=r[at];
        power+=a[k]*a[k]+b[k]*b[k];
    }
    if(power<1.e-7f)return wanted;
    if(radius<5){
        // Final splice must land at the exact end of this source region.
        float e=1.e-8f,corr=0;
        for(int k=0;k<24;k++){
            int idx=centre+offsets[k];if(idx<0 || idx>=n)return wanted;
            if(reverse)idx=n-1-idx;
            float x=l[idx],y=r[idx];
            corr+=x*a[k]+y*b[k];e+=x*x+y*y;
        }
        *lift=.34f*(1-fmaxf(0,fminf(1,2*corr/(power+e))));
        return wanted;
    }
    float best=-1.e5f;
    int pick=centre;
    for(int pass=0;pass<2;pass++){
        int low=pass?pick-6:centre-radius;
        int high=pass?pick+6:centre+radius;
        for(int at=low;at<=high;at+=pass?1:6){
            if(at<lo||at>hi||at+offsets[23]>=n)continue;
            float cross=0,energy=.00000001f;
            for(int k=0;k<24;k++){
                int i=at+offsets[k];if(reverse)i=n-1-i;
                float x=l[i],y=r[i];
                cross+=x*a[k]+y*b[k];energy+=x*x+y*y;
            }
            float distance=(at-centre)/(float)radius;
            float score=2*cross/(energy+power)-.078f*distance*distance;
            if(score>best){best=score;pick=at;}
        }
    }
    *lift=.34f*(1.f-fmaxf(0,fminf(1,best)));
    return best<=-1.e4f?wanted:pick;
}
static inline float warp_sample(const float*x,int n,double pos,double speed){
    int i=(int)pos, j=i+1<n?i+1:i;
    float u=(float)(pos-i);
    float v=x[i]+u*(x[j]-x[i]);
    // Light anti-alias filtering on upward transpositions.
    if(speed>1.10 && i>0 && j+1<n){
        float t=fminf(.25f,(speed-1.1f)*.28f);
        v+=t*((x[i-1]-x[i])*(1-u)+(x[j+1]-x[j])*u);
    }
    return v;
}
static inline void warp_mix(const float*l,const float*r,int n,double pos,double rate,
                            int reverse,float gain,float*a,float*b){
    if(pos<0 || pos>=n)return;
    if(reverse)pos=fmax(0,n-1-pos);
    *a+=gain*warp_sample(l,n,pos,rate);
    *b+=gain*warp_sample(r,n,pos,rate);
}
// A locked splice can be half a cycle apart. Gain compensation cannot
// recover the null. In that case cross more quickly where BOTH waveforms
// are closest. Move the fade inside its original window, never either
// reader or the attack grid. No extra work on a direct read.
static inline void warp_overlap(Warp*w,const float*l,const float*r,int n,int reverse){
    int size=w->fade;
    w->fadeDelay=0;w->fadeLength=size;
    if(size<144 || w->lift<.339f)return;
    // Use the same interpolator as playback. The score is based on the
    // audible centre of the overlap so peaks near its edges cannot mask
    // destructive interference. Equal weights on the stereo channels.
    enum { bins=48 };
    float diff[bins],power[bins],total=0,loss=0;
    for(int k=0;k<bins;k++){
        double t=(k+.5)*size*w->rate/bins;
        float a=0,b=0,c=0,d=0;
        warp_mix(l,r,n,w->old+t,w->rate,reverse,1,&a,&b);
        warp_mix(l,r,n,w->pos+t,w->rate,reverse,1,&c,&d);
        diff[k]=(a-c)*(a-c)+(b-d)*(b-d);
        power[k]=a*a+b*b+c*c+d*d;
        if(k>=bins/4 && k<3*bins/4){
            total+=power[k];loss+=diff[k];
        }
    }
    if(total<1e-7f || loss<1.24f*total)return;
    int width=(int)fmin(size/2,108);
    int half=(int)fmax(2,round(.5*width*bins/size)),pick=bins/2;
    float best=1e30f;
    for(int mid=half;mid<=bins-half;mid++){
        float error=0;
        for(int k=mid-half;k<mid+half;k++){
            float u=(k+.5f-mid)/half;
            error+=(1-u*u)*(diff[k]+.08f*power[k]);
        }
        float offset=(mid-bins/2)/(float)(bins/2);
        error*=1+.35f*offset*offset;
        if(error<best){best=error;pick=mid;}
    }
    int start=pick*size/bins-width/2;
    w->fadeDelay=start<0?0:start>size-width?size-width:start;
    w->fadeLength=width;
    // At the chosen crossing, the two heads often already agree.
    w->lift=0;
}
static inline void warp_read(Warp*w,const float*l,const float*r,int n,int span,
                             int age,int reverse,float gain,float*a,float*b) {
    if(age>=span)return;
    if(!age)start_region(w,0,l,r,n,reverse);
    if(w->region+1<w->regions && age==w->dest[w->region+1])start_region(w,w->region+1,l,r,n,reverse);
    if(age==w->next){
        int j=w->region,k=++w->number,final=k==w->joins;
        double target=w->source[j]+(age-w->dest[j]-k*w->delta)*w->rate;
        w->next=final?w->dest[j+1]:splice_time(w,k+1);
        int extent=w->next-age+(final?0:w->fade);
        double lo=w->source[j]+w->head*w->rate;
        double hi=fmax(lo,w->source[j+1]-extent*w->rate);
        if(final){
            target=w->source[j+1]-(w->dest[j+1]-age)*w->rate;
            lo=hi=target;
        }
        double wanted=target;
        target=fmin(hi,fmax(lo,target));
        w->old=w->pos;
        if(w->period && w->joins>1){
            // Always land at the exact final sample. Instead of forcing
            // one potentially opposite-phase join at the end, apportion
            // the non-integral part of the cycle across all overlaps.
            double phase=w->cycles*k/w->joins;
            double aligned=wanted+(phase-round(phase))*w->period;
            if(aligned<lo)aligned+=w->period;
            if(aligned>hi)aligned-=w->period;
            if(aligned>=lo && aligned<=hi)target=aligned;
            w->pos=target;
            w->lift=0;
        }else{
            w->pos=warp_align(l,r,n,reverse,w->old,target,lo,hi,w->rate,w->fade,&w->lift);
        }
        if(w->adaptive){
            if(w->decay){
                // Reposition the envelope with the reader. The multiplier
                // between splices is fixed, so there is no per-sample exp.
                w->oldLevel=w->level;
                double offset=w->pos-w->source[j]-(age-w->dest[j])*w->rate;
                w->level=exp(w->slope*(age-w->envStart)+w->decay*offset);
            }
            // Measure the actual overlap, independently of the positions
            // used to search for it. Noise needs an equal-power blend,
            // whereas coherent stereo tails already sum at unity.
            float left=1e-10f,right=1e-10f,cross=0;
            for(int i=0;i<48;i++){
                double t=(i+.5)*w->fade*w->rate/48;
                float a=0,b=0,c=0,d=0;
                warp_mix(l,r,n,w->old+t,w->rate,reverse,1,&a,&b);
                warp_mix(l,r,n,w->pos+t,w->rate,reverse,1,&c,&d);
                left+=a*a+b*b;right+=c*c+d*d;cross+=a*c+b*d;
            }
            float corr=fminf(1,fmaxf(0,cross/sqrtf(left*right)));
            w->lift=sqrtf(2/(1+corr))-1;
        }
        warp_overlap(w,l,r,n,reverse);
        w->swap=age;
    }
    float oldGain=gain;
    if(w->decay && age>=w->envStart && age<w->envEnd){
        oldGain*=fmin(1.85,w->oldLevel);gain*=fmin(1.85,w->level);
        w->level*=w->mult;
        if(age>=w->swap && age<w->swap+w->fade)w->oldLevel*=w->mult;
    }
    int local=age-w->swap-w->fadeDelay;
    if(local<w->fadeLength){
        float u=local<=0?0:local/(float)w->fadeLength;
        float mix=u*u*(3-2*u);
        float lift=1.f+4.f*w->lift*mix*(1.f-mix);
        warp_mix(l,r,n,w->old,w->rate,reverse,oldGain*lift*(1-mix),a,b);
        gain=gain*lift*mix;w->old+=w->rate;
    }
    warp_mix(l,r,n,w->pos,w->rate,reverse,gain,a,b);
    w->pos+=w->rate;
}
