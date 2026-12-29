#pragma once
// A four-bar conversation on the A clock. Save a tiny score of what was
// actually played, using relative positions so unequal bars can answer.
static inline void material_bar(MaterialForm*f,int locked,unsigned stamp){
    if(!f->started){
        *f=(MaterialForm){.started=1,.seed=stamp};
    }else if(!locked){
        f->bar++;
        if(!(f->bar&3)){
            memset(f->notes,0,sizeof f->notes);
            f->seed=stamp;
        }
    }
    // Never let a late fill suppress the opening hit. Q holds the current
    // phase and salt even if the transport continues through the next lap.
    f->leaveUntil=f->replyUntil=0;
    f->locked=locked;
}

static inline int material_color(const DubSlot*s,unsigned salt,float x,int busy,int answer,int call){
    float vocal=s->sustain,burst=s->burst,low=s->bass;
    float note=s->tonal*(1-.80f*low),air=s->noise;
    float w[FxCount];
    float detail=x*x;
    w[FxLift]=1.2f-.70f*x+burst*.90f;
    w[FxReverse]=(.65f+2.8f*vocal+air*.6f)*x;
    w[FxRoll]=(.8f+4*burst)*x;
    w[FxBrake]=(.24f+1.8f*vocal+low)*x;
    w[FxRatchet]=(.8f+6*burst)*detail;
    w[FxGrain]=(.4f+10*air+1.4f*vocal)*detail;
    w[FxCatch]=(.48f+3.2f*vocal)*x;
    w[FxStair]=(.56f+6*note)*detail;
    w[FxHalf]=.26f+low*7.5f;
    w[FxGlide]=.48f+note*3.6f;
    if(busy){
        w[FxRatchet]*=1.75f;w[FxStair]*=1.6f;w[FxCatch]*=1.4f;
        w[FxBrake]*=1.6f;w[FxHalf]*=.5f;w[FxLift]*=.6f;
    }
    if(answer){
        // Reply to a roll with a different contour; answer a reversed
        // phrase with a short forward subdivision.
        if(call==FxReverse || call==FxCatch){w[FxRoll]+=2;w[FxRatchet]+=4*x;}
        else{w[FxCatch]+=2;w[FxReverse]+=2;w[FxGlide]+=1;}
        w[call]=0;
    }
    float sum=0;
    for(int i=0;i<FxCount;i++)sum+=w[i];
    double draw=rnd(salt,172)*sum;
    for(int i=0;i<FxCount;i++)if((draw-=w[i])<0)return i;
    return FxLift;
}
static inline int material_fill(int type){
    return type==FxRoll || type==FxStair || type==FxRatchet;
}
static inline MaterialCell material_recall(const MaterialForm*f,int bank,int pos){
    const MaterialCell*row=f->notes[bank];
    if(row[pos].depth)return row[pos];
    // Match slightly displaced hits when alternating two different meters.
    for(int i=1;i<=2;i++){
        if(pos>=i && row[pos-i].depth)return row[pos-i];
        if(pos+i<64 && row[pos+i].depth)return row[pos+i];
    }
    return (MaterialCell){0};
}

// 0 = intentional space, 1 = original, 2 = changed. Never create an onset
// without an actual accepted hit. Depth and mode are fixed for that reader.
static inline int material_plan(MaterialForm*f,const DubSlot*s,int amount,int split,
                                int head,int index,int length,int part,int64_t clock,
                                unsigned pattern,MaterialCell*out){
    if(!amount)return 1;
    int bank=s->group,stage=f->bar&3;
    int pos=((index%length)*4+part)*16/length;
    int end=pos>=48;
    int answer=split && bank && !head && clock<f->replyUntil;
    if(answer && clock<f->leaveUntil)return 0;
    unsigned seed=f->seed+f->bar*2654435769u+97871u*(4u*index+part)+pattern*62927u;
    float x=.01f*amount;
    // Each phrase has its own shape. At the very top every eligible hit
    // still changes; bar one keeps the attack and the ending opens up.
    const float lift[]={.61f,.99f,1.04f,1.23f};
    float movement=lift[stage]+(stage==3 && end?.49f:0);
    if(split)movement*=bank?1.24f:.84f;
    if(head)movement*=.55f;
    float chance=x*x+x*(1-x)*movement;
    MaterialCell past={0};
    if(stage==2 && !answer && !head)past=material_recall(f,bank,pos);
    if(past.depth)chance=fminf(1,2*x);
    if(amount<100 && !answer && rnd(seed,171)>=chance)return 1;
    float depth=amount*(stage==0?.69f:stage==1?.88f:stage==2?.94f:1.f);
    if(end && stage==3)depth*=1.3f;
    if(split && !bank)depth*=.86f;
    if(answer){f->replyUntil=0;depth*=1.15f;}
    int power=(int)fminf(100,fmaxf(1,depth+.5f));
    int type,copies=2;
    if(head && !bank){
        type=s->bass>.52f ? FxHalf:FxLift;
        power=1+power/2;
    }else if(past.depth){
        type=past.effect;
        copies=past.count;
        // Repeat the idea but change one parameter, within the live knob's cap.
        if(material_fill(type))copies=copies>=4?3:4;
        power=(int)fminf(power,fmaxf(1,past.depth*(end?1.24f:.88f)));
        seed=past.seed+19u;
    }else{
        float intensity=power*.01f;
        type=material_color(s,seed,intensity,stage==3 && end,answer,f->call);
        double pick=rnd(seed,174);
        if(power>76 && (pick>.65 || (stage==3 && end)))copies=6;
        else if(power>50 && pick>.35)copies=4;
        else if(power>24 || type!=FxRoll)copies=3;
    }
    // A sustained recording gets a single gesture, even when recalling a
    // roll played by a short attack earlier in the phrase.
    if(s->role==MaterialLong && material_fill(type)){
        type=type==FxStair?FxGlide:type==FxRatchet?FxBrake:FxReverse;
        copies=1;
    }
    *out=(MaterialCell){type,copies,power,seed};
    if(stage<2 && !head && !f->locked)f->notes[bank][pos]=*out;
    if(split && !bank && amount>=35 && (material_fill(type) || type==FxCatch || type==FxReverse)){
        f->call=type;
        f->leaveUntil=clock+(amount>=75?9:6);
        f->replyUntil=clock+29;
    }
    return 2;
}
