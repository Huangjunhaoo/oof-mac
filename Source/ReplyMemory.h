#pragma once

// A quote describes accents measured in the other player's performance.
// Keep their spacing in sixteenths, even across unequal or alternating bars.
// The attack itself always comes from the responder's own material.
typedef struct { int age,start,width; float tap[ThemeWidth]; } ReplyFigure;

// Archive exactly one short, accented cell per completed measure. A
// measure with no identifiable rhythm still occupies its place in time.
// The two-to-four-bar exchange below remains independent of this archive.
static void remember_theme(DrumHistory*h){
    DrumTheme*f=&h->themes[h->themeHead];
    *f=(DrumTheme){0};
    h->themeHead=(h->themeHead+1u)%ThemeBars;
    if(h->themeCount<ThemeBars)h->themeCount++;
    int n=h->bar;
    float hi=0,lo=1.e5f;
    for(int i=1;i<=n;i++){
        float p=past_step(h,i).power;
        hi=fmaxf(hi,p);lo=fminf(lo,p);
    }
    if(hi<.06f || hi-lo<.20f*hi)return;
    float gate=lo+.47f*(hi-lo);
    for(int i=0;i<n;i++){
        float head=past_step(h,n-i).power;
        if(head<gate)continue;
        int count=1,last=0;
        float detail=0;
        for(int k=1;k<ThemeWidth && i+k<n;k++){
            float p=past_step(h,n-i-k).power;
            if(p<gate)continue;
            if(++count>4)break;
            // Favour an identifiable skip or an asymmetric pickup over
            // uniform quarter-note time and solid strings of sixteenths.
            if(count==3 && k-last!=last)detail+=.35f;
            if(k-last>1 && k-last!=4)detail+=.19f;
            last=k;
            if(!(i%4) && !(k%4) && count==2)continue;
            float quality=(head+p)*.37f/hi+.37f*fabsf(head-p)/hi+detail+
                          .19f*(count==3)+.11f*((i+k)%4!=0)-.21f*(count==k+1);
            if(quality<=f->strength)continue;
            f->strength=quality;f->start=i;f->width=k+1;
        }
    }
    for(int i=0;i<f->width;i++){
        float p=past_step(h,n-f->start-i).power;
        if(p>=gate)f->tap[i]=p/hi;
    }
}

// At the second eight-bar statement recall the opening. Later returns
// favour that same idea at 12 and 16 bars, not the newest loud fill.
static const DrumTheme*theme_figure(const DrumHistory*h,unsigned turn){
    const DrumTheme*best=NULL;
    float score=0;
    for(unsigned age=8;age<=h->themeCount;age++){
        const DrumTheme*t=&h->themes[(h->themeHead+ThemeBars-age)%ThemeBars];
        if(!t->width)continue;
        float value=t->strength+.40f*((age&7u)==(turn&7u))+.19f*(age==16);
        if(value>score){score=value;best=t;}
    }
    return best;
}

static ReplyFigure recall_figure(const DrumHistory*h,unsigned lastQuote,unsigned turn){
    ReplyFigure figure={0};
    float best=0;
    int end=0,rank=0,recent=0,recentLength=0;
    // The peer may be halfway through a measure. Its partial bar neither
    // counts as a turn nor becomes part of the previous complete measure.
    for(int age=1;age<=h->size && rank<4;age++){
        if(!h->measureStart[(h->head+ListenSteps-age)%ListenSteps])continue;
        int length=age-end;
        end=age;
        if((length==age && age<h->bar) || length>BarSteps)continue;
        if(++rank==1){recent=age;recentLength=length;continue;}
        // Never quote the same bar twice, or reach back past a quote.
        // clock counts committed steps, including across a ring wrap.
        if(lastQuote && h->clock-lastQuote<(unsigned)age)break;
        // Each bar gets a stable minimum delay. Varying the wait gives
        // longer memories a chance before a newer motif takes over.
        unsigned wait=2u+mix(h->clock-(unsigned)age)%3u;
        if((unsigned)rank<wait)continue;
        float high=0,low=1.e5f,contrast=0;
        for(int j=0;j<length;j++){
            float p=past_step(h,age-j).power;
            high=fmaxf(high,p);low=fminf(low,p);
            if(j<recentLength)contrast=fmaxf(contrast,fabsf(p-past_step(h,recent-j).power));
        }
        if(high<.06f || high-low<.18f*high)continue;
        // A fixed ostinato already informs immediate accompaniment.
        // Bring it back as a variation just once in a four-bar phrase.
        if(length==recentLength && contrast<.12f*high && (turn&3u))continue;
        float gate=low+.54f*(high-low);
        int prior=-1,first=-1;
        for(int j=0;j<length;j++){
            float p=past_step(h,age-j).power;
            if(p<gate)continue;
            if(prior>=0 && j-prior<=5){
                int begin=first>=0 && j-first<=6?first:prior;
                // Prefer a distinctive pickup, a change of emphasis or
                // two unequal intervals over plain quarter-note time.
                float a=past_step(h,age-begin).power/high,b=p/high;
                float value=.46f*(a+b)+.31f*fabsf(a-b)+.13f*(j%4!=0)+
                            .10f*(begin%4!=0)+.08f*(j-prior!=4);
                if(begin!=prior)value+=.16f+.24f*(prior-begin!=j-prior);
                value+=.15f*(rank-2);
                if(value>best){
                    best=value;figure=(ReplyFigure){.age=age,.start=begin,.width=j-begin+1};
                    for(int k=0;k<figure.width;k++){
                        float q=past_step(h,age-begin-k).power;
                        if(q>=gate)figure.tap[k]=q/high;
                    }
                }
            }
            first=prior;prior=j;
        }
    }
    return figure;
}

// The ordinary dialogue planner still chooses complete, replayable seeds.
// Bias that search towards a displaced figure in a real opening. Exchange
// the emphasis of the two outside strokes or turn the intervals around.
// Do not move the downbeat, overwrite a rest, or turn up the accompanist.
static int delayed_reply(DSP*d,const DrumHistory*h,BarGrid grid,FormSpan span,
                              unsigned roles,int index,int n,uint64_t open,Invitation*line){
    if(n<3 || h->size<2 || d->v[3]<=0 || d->v[6])return 0;
    int slot=d->v[15],trade=slot==JazzTrade;
    unsigned turn=d->localBars-1u;
    if(trade && ((turn&7u)>=4u)!=(d->trackMask==RouteB))return 0;
    ReplyFigure f={0};
    unsigned phrase=turn&7u;
    // At moderate depth the first turn is a literal reprise. Answer
    // on the first open turn instead, without editing the reprise.
    if(d->v[3]<65 && (d->form.lap&3u)==1u)phrase=0;
    // Leave a breathing bar between quotes. At medium evolution retain
    // only the reprise; open the intervening variations progressively.
    const DrumTheme*theme=NULL;
    if(h->themeCount>=8 && !(phrase&1u) &&
       d->v[3]>=(phrase==0?32:phrase==4?48:phrase==2?65:82))
        theme=theme_figure(h,turn);
    if(theme){
        f.start=theme->start;f.width=theme->width;
        memcpy(f.tap,theme->tap,sizeof f.tap);
    }else f=recall_figure(h,d->heard.lastQuote,turn+1u);
    if(!f.width)return 0;
    unsigned variation=mix(turn*173u+(unsigned)(f.start+f.width*31));
    int reverse=theme?phrase==4:(int)(variation&1u);
    int pos=-1;
    float best=0;
    for(int i=1;i+f.width<=n;i++){
        float score=0;
        for(int j=0;j<f.width;j++){
            int at=i+j;
            if(!(open&(UINT64_C(1)<<at)) ||
               (!trade && phrase_role(roles,span,index+at)==VoiceYield)){score=-1;break;}
            if(!f.tap[reverse?f.width-1-j:j])continue;
            if(grid_start(grid,index+at) || !d->s[grid_index(d,grid,index+at)].audible){
                score=-1;break;
            }
            // Preserve the ride pulse and favour places the style can
            // actually accent. A brush can answer on an eighth or pickup.
            float flexible=at%grid.unit?.16f:0.f;
            if(slot==JazzSwing || slot==JazzBrush)
                flexible=at%4==2 || (slot==JazzBrush && at==n-1)?.48f:0.f;
            score+=.71f+flexible-line[at].hit.power;
        }
        if(score<=0)continue;
        if(theme){
            // Statement, displaced answer, reversed intervals, crescendo.
            int target=f.start+(phrase==2?grid.unit/2:0);
            score+=.42f/(1+abs(i-target))+.25f*(phrase==6)*(float)i/n;
        }else score+=.16f*(i!=f.start)+.095f*(float)rnd(variation,i);
        if(score>best){best=score;pos=i;}
    }
    if(pos<0)return 0;
    float strength=(.48f+.017f*d->v[3])*(theme?1.52f:1.f);
    // Let the answer stand out from the neighbouring subdivisions.
    // The ride and brush profiles can vary an eighth offbeat only once
    // per quarter, so give the surrounding skips a full beat of space.
    int space=slot==JazzSwing || slot==JazzBrush?4:1;
    for(int j=pos-space;j<pos+f.width+space;j++){
        if(j<1 || j>=n || (j>=pos && j<pos+f.width) || !(open&(UINT64_C(1)<<j)))continue;
        if(grid_start(grid,index+j) || (!trade && phrase_role(roles,span,index+j)==VoiceYield))continue;
        if(space==4 && j%4!=2)continue;
        if(line[j].reply<=0)line[j].reply=-.47f*strength;
    }
    for(int j=0;j<f.width;j++){
        float tap=f.tap[reverse?f.width-1-j:j];
        if(theme){
            if(phrase==2 && j==0)tap*=.64f;
            if(phrase==6)tap*=.58f+.74f*j/(f.width-1);
        }else if(tap && (j==0 || j==f.width-1))
            tap*=((j==0)==((variation&2u)!=0))?.61f:1.13f;
        float target=tap?tap*(1.f-.66f*line[pos+j].hit.power):-.62f;
        line[pos+j].reply=.28f*line[pos+j].reply+strength*target;
    }
    if(!theme)d->heard.lastQuote=h->clock-(unsigned)f.age+1u;
    return 1;
}
