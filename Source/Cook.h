#pragma once
// Replay only onsets measured in the input performance. One copied sound
// per event. No fallback rhythm, no clock-triggered fill of empty spaces.
// Called on a private pool before prepare.
int sprout_phrase(DSP*d,int bars,int count,const float*position,const float*velocity){
    if(!d||!position||!velocity||!d->v[11]||d->sourceSteps||count<1||count>CookMax||
            count!=d->count||bars<1||bars>2)return 0;
    for(int i=0;i<count;i++){
        if(!isfinite(position[i])||position[i]<0||position[i]>=1||
           (i&&position[i]<=position[i-1])||!isfinite(velocity[i])||
           velocity[i]<=0||velocity[i]>1)return 0;
    }
    memcpy(d->position,position,sizeof(float)*count);
    memcpy(d->velocity,velocity,sizeof(float)*count);
    d->cookBars=bars;d->cookCount=count;
    d->v[12]=valid_bar(d->v[31])*bars;
    return 1;
}
int sprout_timing(DSP*d,int frames48,int tempo10){
    if(!d || !d->cookCount || d->sourceSteps || frames48<128 || frames48>12*SR ||
       tempo10<200 || tempo10>4800)return 0;
    d->freeFrames=frames48;
    d->reference10=tempo10;
    return 1;
}
// A single contiguous copy keeps breath, fricatives and relative dynamics.
// Clip boundaries come from this exact performance, never the drum donor.
int sprout_speech(DSP*d,const float*l,const float*r,int frames,double rate){
    if(!d || !d->freeFrames || d->speech || d->sourceSteps || !l || !r || !isfinite(rate)
       || rate<8000 || rate>384000 || frames<16 || frames>rate*12+1
       || fabs((double)frames*SR/rate-d->freeFrames)>1.25)return 0;
    float* pcm=malloc((size_t)frames*2*sizeof(float));
    if(!pcm)return 0;
    float peak=0;
    for(int i=0;i<frames;i++){
        pcm[i]=isfinite(l[i])?l[i]:0;
        pcm[frames+i]=isfinite(r[i])?r[i]:0;
        peak=fmaxf(peak,fmaxf(fabsf(pcm[i]),fabsf(pcm[frames+i])));
    }
    if(peak<1e-5f){free(pcm);return 0;}
    for(int j=0;j<d->cookCount;j++){
        int from=(int)lround((double)d->position[j]*frames);
        int to=j+1<d->cookCount?(int)lround((double)d->position[j+1]*frames):frames;
        if(from<0 || to>frames || to-from<16){free(pcm);return 0;}
        d->syllable[j]=(Clip){.l=pcm+from,.r=pcm+frames+from,.rate=rate/SR,.len=to-from,
            .peak=d->velocity[j]*peak,.color=d->s[j].color};
    }
    d->speech=pcm;d->voiceGain=fminf(16.f,.70f/peak);
    return 1;
}
// Pull strong attacks towards sixteenths without collapsing two syllables
// into one. Never shift the original slice boundaries or the free take.
static double cook_time(const DSP*d,int j,int steps){
    if(j>=d->cookCount)return steps;
    double at=(double)d->position[j]*steps;
    if(!d->freeFrames || !d->v[MeterActive])return at;
    double gap=(round(at)-at)*(.52+.32*d->velocity[j]);
    double before=j?at-(double)d->position[j-1]*steps:at;
    double after=j+1<d->cookCount?(double)d->position[j+1]*steps-at:steps-at;
    return at+fmax(-.38*before,fmin(.38*after,gap));
}
// Shape existing syllables only. Spacing is relative to this take's mean
// interval, so a pause still opens a phrase when the tempo changes.
static void cook_accents(const DSP*d,int steps,int signature,int style,float*gain){
    int n=d->cookCount,beats=sig_beats(signature),unit=sig_unit(signature);
    float sum=0,weight=0;
    for(int start=0;start<n;){
        int end=start+1;
        while(end<n && (d->position[end]-d->position[end-1])*n<1.55f)end++;
        for(int j=start;j<end;j++){
            int prev=j?j-1:n-1,next=j+1<n?j+1:0;
            float pos=d->position[j],v=d->velocity[j];
            float before=(pos-d->position[prev]+(j==0))*n;
            float after=(d->position[next]-pos+(next==0))*n;
            float contrast=v-.5f*(d->velocity[prev]+d->velocity[next]);
            // Longer runs taper a little more. A strong inflection inside
            // a run still outweighs the taper and the metrical emphasis.
            float slope=(start+end-1-2*j)/(float)(end-start+2);
            float at=pos*steps;
            int beat=(int)roundf(at/unit);
            float head=(sig_mask(signature)&(1<<(beat%beats)))?fmaxf(0,1-1.6f*fabsf(at-unit*beat)):0;
            float score=.60f*v+.28f*contrast+.11f*slope+.16f*head
                +.24f*(before-1)/(before+1)+.10f*(after-1)/(after+1);
            float w=.16f+.84f*v;
            gain[j]=score;sum+=w*w*score;weight+=w*w;
        }
        start=end;
    }
    // Center the contrast using the original hit energies. Limit the lift
    // even on the loudest vowel, which may already carry a group accent.
    float center=sum/weight;
    for(int j=0;j<n;j++){
        float delta=gain[j]-center;
        gain[j]=style==2?fminf(1.12f,fmaxf(.69f,1+.83f*delta)):
                         fminf(1.075f,fmaxf(.83f,1+.46f*delta));
    }
}
static void cook_step(DSP*d,int index,double step,unsigned seed,const Profile*feel,int late,int style){
    int bend=style>=0;
    int n=d->cookCount,steps=d->v[12];
    if(!index)d->cookHits=0;
    int span=(int)ceil(d->frames);
    int source=d->speech?d->v[CookSource]:0;
    int signature=d->v[MeterActive],accentStyle=d->live.dub.material.style;
    int freeTime=d->freeFrames && !signature;
    float accent[CookMax];
    int shaped=0;
    float density=d->v[1]*.01f,human=d->v[4]*.01f,chaos=d->v[2]*.01f;
    d->v[18]=0;
    for(int j=0;j<n;j++){
        double here=cook_time(d,j,steps);
        if(here<index)continue;
        if(here>=index+1)break;
        unsigned h=mix(seed+4909u*j);
        float strength=d->velocity[j];
        // Thin the quiet syllables first. Exact timing is retained at
        // neutral settings, including several events inside one sixteenth.
        if(density<=0 || rnd(h,27)>density+(1-density)*strength*strength*density)continue;
        if(d->phrase.thin && strength<.74f*d->phrase.thin/8.f && !group_start(d,index))continue;
        int which=rnd(h,1)<chaos*(1-.78f*strength)?alternate(d,j,chaos,h):j;
        int rev=0;
        if(bend && !morph_gesture(style) && !group_start(d,index)){
            if(style==1 && strength<.74f)continue;
            if(style==4 || style==5)rev=1;
            if(style!=1 && style!=3 && style!=4)which=alternate(d,which,1,h);
        }
        int start=(int)llround((here-index)*step+d->frames-step);
        int offset=start+late;
        if(offset<0)offset=0;
        offset+=(int)(human*fmin(700.,step*.075)*rnd(h,12));
        if(offset>=span)offset=span-1;
        float dynamics=1-human*.19f*rnd(h,10);
        if(feel&&feel->n)dynamics*=groove_weight(d,index,feel);
        if(source==2)dynamics*=.63f;
        if(n>1 && signature && (accentStyle==1 || accentStyle==2)){
            if(!shaped){cook_accents(d,steps,signature,accentStyle,accent);shaped=1;}
            dynamics*=accent[j];
        }
        // Leave room for a neighbouring onset even inside the same cell.
        int until=(int)lround((cook_time(d,j+1,steps)-here)*step);
        // Without a meter use the actual interval and syllable order.
        // The arbitrary 64 display cells can be shorter than a flam.
        int space=until-(offset>start?offset-start:0);
        if(!freeTime && span-offset<space)space=span-offset;
        // Both readers start at one measured onset. Mode changes affect
        // the following onset and never reopen the audio device.
        for(int isVoice=0;isVoice<=1;isVoice++){
            if(source!=2 && source!=isVoice)continue;
            Clip*c=isVoice?&d->syllable[which]:&d->s[which];
            double rate=c->rate*d->pitchRatio;
            if(bend && style==6)rate*=2;
            int dur=(int)((c->len-1)/rate);
            if(isVoice && dur>until)dur=until;
            if(bend && style==3)dur=(int)fmin(dur,step*.48);
            if(dur<2)continue;
            float g=dynamics*(isVoice?d->voiceGain:(.16f+.84f*strength));
            if(style==MorphFlam && (!freeTime || j))
                morph_perform(d,style,freeTime?j:index,h,c,rate,g,offset,space);
            Voice*v=d->voices+((d->head++)%16);
            int fade=(int)fmin(isVoice?128:480,dur/4);
            *v=(Voice){c,rev?c->len-1.:0,rev?-rate:rate,dur,0,offset,fade,g};
        }
        d->v[10]=which;d->cookHits++;
    }
    d->v[CookHits]=d->cookHits;
}
