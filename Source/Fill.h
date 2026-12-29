#pragma once
// G uses the lane's own attacks and the normal reader. Rank once during
// import, never search the full clip list on the real-time thread.
static void fill_palette(DSP*d){
    FillPalette*p=&d->palette;
    *p=(FillPalette){0};
    for(int i=0;i<d->nactive;i++){
        int at=d->active[i];
        Clip*c=d->s+at;
        // Use the same stereo descriptors for loops and free one-shots.
        // The legacy colour of a one-shot is left-channel only.
        Timbre t=d->v[11]?timbre_measure(c->l,c->r,c->len,c->rate):c->timbre;
        float low=t.low,high=t.high;
        c->fillBass=low*t.confidence;c->fillAir=high*t.confidence;
        float tone[3]={low,1.f-fabsf(low-high),high};
        float onset=d->v[11]?1.f:c->rise>=0 && c->rise<.23f?1.f:c->map.n?.51f:.14f;
        float strength=onset*sqrtf(c->peak)*(.55f+.45f*c->weight);
        // Keep actual attacks in the bright pool. A weak noise floor
        // must not rank above an audible offbeat just for being bright.
        float detail=onset*sqrtf(c->peak)*(.65f+.35f*c->weight);
        if(strength>p->power){p->power=strength;p->strong=at;}
        for(int band=0;band<3;band++){
            // Light offbeats can be much quieter than the snare. Rank
            // brightness ahead of peak level for these strokes only.
            float score=band==2 ? detail*(.24f+high*high)
                                : strength*(.24f+.76f*tone[band]);
            int clip=at;
            for(int k=0;k<FillChoices;k++)if(score>p->rank[band][k]){
                float prev=p->rank[band][k];int j=p->clip[band][k];
                p->rank[band][k]=score;p->clip[band][k]=clip;
                score=prev;clip=j;
            }
        }
    }
}
void sprout_fill_preset(DSP*d,int level,int density,int pattern){
    if(!d)return;
    if(level<0 || level>150 || density<25 || density>150 || pattern<0 || pattern>4){
        d->fillPreview=0;return;
    }
    d->fillPreview=(unsigned)level|((unsigned)density<<8)|((unsigned)pattern<<16);
}
static int fill_level(const DSP*d){
    return d->phrase.preset ? (int)(d->phrase.preset&255):d->v[FXReplyLevel];
}
static void phrase_cancel(Phrase*p){
    p->preset=0;
    p->playing=p->queued=p->stop=p->blank=p->remaining=0;
    p->events=p->hits=0;
}
static int fill_available(const DSP*d){
    return d && d->trackPercent && d->v[1] && d->nactive && !d->cookCount;
}
// The backing lane keeps its own grouping even across unlike bars.
static int fill_anchor(BarGrid g,int at){
    if(!at)return 1;
    if(at%g.unit)return 0;
    if(g.mask>1)return grid_start(g,at);
    int beat=at/g.unit;
    if(g.beats==4)return beat==2;
    if(g.beats==6)return beat==3;
    if(g.beats==8)return beat==3 || beat==6;
    return beat<16 && (scratch_groups(g.beats,0)&(1u<<beat))!=0;
}
// A higher score suits a lead. Inspect one calibrated bar only on a
// fresh G edge. Use relative accents, not how hot each file was recorded.
static float fill_role(const DSP*d,int recent){
    BarGrid g=playing_grid(d);
    int bar=g.beats*g.unit,cur=d->v[9],tails=d->v[11];
    if(bar<1 || bar>BarSteps || !d->count)return 0;
    int start=cur>0?cur-cur%bar:0;
    float weight=0,low=0,bright=0,anchors=0,between=0;
    int strong=0;
    for(int i=0;i<bar;i++){
        int anchor=fill_anchor(g,i);
        strong+=anchor;
        const Clip*c=d->s+grid_index(d,g,start+i);
        if(!c->audible)continue;
        // Do not treat a decay over several cells as a string of hits.
        float onset=tails || (c->rise>=0 && c->rise<.25f)?1.f:c->map.n?.62f:.16f;
        float w=(.36f+.64f*c->weight)*onset;
        weight+=w;low+=w*c->fillBass;bright+=w*c->fillAir;
        if(anchor)anchors+=w*(.65f+.35f*c->fillBass);
        else between+=w*(i%g.unit?1.f:.55f);
    }
    float tone=(bright-low)/fmaxf(1.f,weight);
    float detail=between/fmaxf(1.f,bar-strong);
    float root=anchors/fmaxf(1.f,strong);
    float lead=.39f*tone+.34f*detail-.38f*root;
    // Completed dry attacks reflect live density, rests and rearrangement.
    const DrumHistory*h=&d->heard;
    int n=h->size<bar?h->size:bar;
    if(n>recent)n=recent;
    if(!d->v[6] && n>=g.unit*2){
        float activity=0,colour=0;
        for(int j=1;j<=n;j++){
            PlayedStep hit=h->ring[(h->head+ListenSteps-j)%ListenSteps];
            float strength=fminf(1.f,hit.power*1.6f);
            activity+=strength;
            colour+=strength*(hit.high-hit.low);
        }
        lead+=(.19f*activity+.16f*colour)/n;
    }
    return lead;
}
// Never transfer a queued or sounding fill. Repeated presses cancel or
// stop its original clock. A cancelled cue consumes no turn.
static int fill_owner(DSP*a,DSP*b,int route,int command){
    if(route!=RouteBoth)return route;
    if(b && (b->phrase.queued || b->phrase.playing))return RouteB;
    if(a->phrase.queued || a->phrase.playing)return RouteA;
    if(!(command&1) || !fill_available(b))return RouteA;
    if(!fill_available(a))return RouteB;
    // The newest cell is still sounding. Exclude the previous G phrase
    // and its deliberately thinned accompaniment from both histories.
    int recent=a->plainSteps>0 ? a->plainSteps-1:0;
    float delta=fill_role(a,recent)-fill_role(b,recent);
    if(fabsf(delta)>.16f)return delta>0?RouteA:RouteB;
    if(a->v[6] && a->lastFill)return a->lastFill;
    return a->lastFill==RouteB ? RouteA:RouteB;
}
static void fill_command(DSP*d,int command,int bypass){
    Phrase*p=&d->phrase;
    if(bypass || (command&2) || !d->v[1] || !d->trackPercent){
        phrase_cancel(p);
        d->v[29]=d->v[30]=d->v[32]=0;
        if(bypass || !d->v[1] || !d->trackPercent)return;
    }
    if(!(command&1))return;
    if(p->queued)phrase_cancel(p);
    else if(p->playing)p->stop=!p->stop;
    else if(!fill_available(d)){p->blank=4;}
    else{
        p->blank=0;
        int unit=p->unit,bar=unit*p->beats;
        int now=d->v[9]<0?0:d->v[9]%bar;
        // If the attack has just sounded, count it as the start instead
        // of repeating it. A final-beat gesture uses the remaining cells.
        int close=d->idx && d->frames>0 && !(now%unit) &&
            d->stepFrames-d->frames<=fmin(4320.,.80*d->stepFrames);
        p->queued=close || now>=bar-unit ? 2:1;
        d->v[30]=p->queued==2?1:unit-now%unit;
    }
    d->v[29]=p->queued?1:p->playing?(p->stop?3:2):p->blank?-1:0;
    if(!p->playing && !p->queued)d->v[30]=0;
}
// Work in groups, e.g. 3+3 or 2+2+3, and restart the accent figure at
// each group boundary. A priority of 200 is a structural rest: the density
// knob can add grace strokes without ever erasing the shape of the phrase.
static void fill_plan(DSP*d,BarGrid grid,int at,int pattern,int density){
    Phrase*p=&d->phrase;
    int end=at+p->remaining,start=p->start,span=end-start;
    int grouped=grid.mask>1;
    int lastGroup=end-grid.unit;
    if(grouped)for(int i=end-1;i>0;i--)if(grid_start(grid,i)){lastGroup=i;break;}
    p->pattern=pattern;p->density=density;p->events=p->hits;
    int base=0,strokes=0,pairs=0;
    for(int i=0;i<end;i++){
        if(grid_start(grid,i) || (!grouped && !(i%4)))base=i;
        if(i<at)continue;
        int j=i-start,left=end-i,group=i==base,pos=(i-base)%4;
        int closing=i>=lastGroup || left<=4;
        int phase=j*3/span;
        int rank=200,accent=0,extra=0;
        // The first accent, a reply, then a short lead back to the one.
        switch(pattern){
            case 1: // rolls in pairs, not a continuous machine-gun stream
                rank=pos==0?28:pos==1?58:pos==2?83:200;
                accent=pos==0 || (pos==2 && closing);
                extra=pos==1 && (closing || density>=116);
                break;
            case 2: // anticipate the beat, leave its strong subdivision empty
                rank=pos==0?102:pos==1?49:pos==2?200:34;
                if(pos==0 && !grouped && j>0 && j%8==4)rank=200;
                accent=pos==3 || (pos==1 && (grouped || phase==1));
                extra=pos==3 && (closing || density>=105);
                break;
            case 3: // deliberate stops on both sides of a single response
                rank=pos==0?40:pos==3?74:200;
                accent=pos==0;
                if(grouped && !group && pos==0)rank=200;
                break;
            case 4: // half-time, straight, then a compact roll
                rank=phase==0?(pos==0?30:200):phase==1?(pos%2?200:54):(pos%2?77:40);
                accent=pos==0 || phase==2;
                extra=phase==2 && pos%2;
                break;
            default:{
                // Leave the start open even at 150%. Rotate the answer,
                // never its arrival. A locked performance repeats exactly.
                int turn=(int)(p->seed%3u);
                int pulse=(j+(turn==1?1:0))%4;
                rank=pulse==0?42:pulse==1?200:pulse==2?74:53;
                if(turn==2 && j%4==2)rank=200;
                accent=pulse==3;
                if(j==1 && span>=5)rank=200;
                if(j==2 && span>=6){rank=38;accent=1;}
                if(j==3 && span>=8)extra=1;
                if(closing && left<=4){rank=left==4 && span>5?200:54;}
                break;
            }
        }
        if(grouped && group){rank=25;accent=1;}
        // A strong entrance, two contrasting hands into the last accent,
        // then one empty cell. Even a single remaining eighth has a shape.
        if(left==3 && pattern!=3){
            rank=52;
            extra=pattern!=2 || span<=4;
        }
        if(left==2 && span>=3){
            rank=25;accent=1;extra=0;
            if(pattern==2 && span>=5){rank=200;accent=0;}
        }
        if(left==4 && pattern==2 && span>=5){rank=32;accent=1;extra=1;}
        if(left==1 && span>=3)rank=200;
        if(j==0){rank=25;accent=1;extra=span<=2 || (span>=5 && pattern!=3 && density>=90);}
        if(left==1 && span==2){rank=pattern==3?200:48;accent=1;extra=0;}
        int fast=d->stepFrames<4200;
        if(fast && !accent && rank<200)rank+=34;
        p->hit[i]=density>=rank;
        p->accent[i]=accent;
        p->extra[i]=extra && p->hit[i] && density>=64 && !fast;
        p->events+=p->hit[i];
        strokes+=p->hit[i];pairs+=p->extra[i];
    }
    // Distribute velocity across the phrase. Full rolls have more attacks
    // than the source; keep the contrast by easing subordinate strokes,
    // without a compressor, a fader change or any gain on the other deck.
    float load=(strokes+.48f*pairs)/p->remaining;
    p->balance=span<4?.96f:fmaxf(.68f,1.f-.74f*fmaxf(0,load-.42f));
}
static void phrase_step(DSP*d,int index,int compare){
    Phrase*p=&d->phrase;
    BarGrid g=playing_grid(d);
    int bar=g.beats*g.unit,at=index%bar;
    if(p->blank)p->blank--;
    if(p->playing && (!at || --p->remaining<=0 || (p->stop && at%g.unit==0)))phrase_cancel(p);
    if(compare || !d->v[1] || !d->trackPercent)phrase_cancel(p);
    int first=p->queued && (p->queued==2 || !(at%g.unit));
    if(first){
        p->playing=1;p->queued=0;p->hits=0;p->start=at;p->last=-1;
        p->remaining=bar-at;
        if(p->remaining>g.cycle-index)p->remaining=g.cycle-index;
        p->seed=mix((unsigned)d->performance+97u*(unsigned)index+37u*(d->v[6]?0u:d->styleMeasure));
    }
    if(p->playing){
        int pattern=p->preset?(int)(p->preset>>16):d->v[FXReplyShift];
        int density=p->preset?(int)((p->preset>>8)&255):d->v[FXReplyDensity];
        if(first || pattern!=p->pattern || density!=p->density)fill_plan(d,g,at,pattern,density);
    }
    p->sample=0;
    p->observed.span=(int)fmin(MaxBins*BinFrames,ceil(d->frames));
    if(d->v[11] || d->cookCount)memset(p->observed.bin,0,sizeof p->observed.bin);
    if(!compare && d->v[26] && (d->trackMask&d->v[RouteThin])){
        int depth=d->v[FXThinDepth],rise=d->v[FXThinRise];
        if(p->thinAge<16)p->thinAge++;
        p->thin=p->thinAge>=rise?depth:(depth*p->thinAge+rise-1)/rise;
    }else p->thin=p->thinAge=0;
    d->v[27]=p->thin;
    d->v[29]=p->queued?1:p->playing?(p->stop?3:2):p->blank?-1:0;
    d->v[30]=p->playing?p->remaining:p->queued?g.unit-at%g.unit:0;
    d->v[32]=p->events;
}
static int fill_clip(DSP*d,int at,int band){
    Phrase*p=&d->phrase;
    const FillPalette*k=&d->palette;
    int which=k->clip[band][0];
    for(int j=1;j<FillChoices;j++){
        int alt=k->clip[band][j];
        if(k->rank[band][j]<.66f*k->rank[band][0])break;
        if(alt!=p->last && (which==p->last || rnd(p->seed+at,j)<.23)){which=alt;break;}
    }
    const Clip*c=&d->s[which],*strong=&d->s[k->strong];
    if(c->rms<.28f*strong->rms && c->peak<.65f*strong->peak)
        which=k->clip[1][0];
    return which;
}

// A second hand on the 32nd grid. Use a different real attack at its
// existing pitch; never speed up the original or rearrange the transport.
// End before the next cell so cancelling, comparing and returning to the
// downbeat cannot carry a retrigger across that edge.
static void fill_second_hand(DSP*d,int at,int first,int span,int tails,float gain){
    Phrase*p=&d->phrase;
    if(!p->extra[at] || span<4200 || p->thin || gain<=0)return;
    const Clip*main=d->s+first;
    if(!tails && (main->map.n || main->rise>.22f))return;
    int which=fill_clip(d,at+31,p->accent[at]?1:2);
    if(which==first)which=fill_clip(d,at+23,1);
    Clip*c=d->s+which;
    if(!tails && (c->rise<0 || c->rise>.21f || c->map.n)){
        c=d->s+d->palette.strong;
        if(c->rise<0 || c->rise>.21f || c->map.n)return;
    }
    double rate=(!tails && d->v[40]?c->len/(double)span:c->rate)*d->pitchRatio;
    double head=tails?0:c->rise*c->len;
    double pos=fmax(0.,head-rate*96.);
    int delay=span/2-(int)lround((head-pos)/rate);
    int length=(int)fmin(span-delay,(c->len-1.-pos)/rate);
    if(length<144 || delay<=0)return;
    float velocity=gain*(p->accent[at]?.64f:.88f);
    int fade=length/3<648?length/3:648;
    d->voices[d->head++%16]=(Voice){c,pos,rate,length,0,delay,fade,velocity};
    if(!tails && delay+length>d->rollLeft)d->rollLeft=delay+length;
}
