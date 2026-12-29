#pragma once
// Phrase memory stores played notes, never audio or future events. Clock it
// in the source lane's own bars. Positions are fractions of that bar, so an
// answer in 5/8 can quote the contour of a 7/8 call without moving any hit.
typedef struct {unsigned char pos,degree,accent;} ResEvent;
typedef struct {int count;ResEvent notes[BarSteps];} ResBar;
typedef struct {
    ResBar bar[3];
    int now,turn,key,direction,voiced,voicing[3];
} ResLine;
typedef struct {unsigned start,stamp;int key,leader,root;} ResHarmony;

static inline int res_signature(ResPatch p){return 1+p.scale*12+p.root;}
static inline const ResBar* res_ago(const ResLine*m,int ago){return &m->bar[(m->now+3-ago)%3];}
static inline void res_barline(ResLine*m){
    if(!m->key)return;
    // Forget after two empty measures. Existing tails keep their own poles.
    if(!res_ago(m,0)->count && !res_ago(m,1)->count){m->key=0;return;}
    m->now=(m->now+1)%3;
    m->bar[m->now].count=0;
    m->turn=(m->turn+1)%4;
}
static inline void res_remember(ResLine*m,int pos,int degree,int strong){
    ResBar*b=&m->bar[m->now];
    if(b->count<BarSteps)b->notes[b->count++]=(ResEvent){pos,degree,strong};
}
static inline int res_reflect(int degree,int span){
    int period=2*(span-1);
    degree%=period;
    if(degree<0)degree+=period;
    return degree<span?degree:period-degree;
}
// Pick the closest played position, favouring an accent in a tie.
static int res_match(const ResBar*b,int pos){
    int best=1024,idx=0;
    for(int i=0;i<b->count;i++){
        int cost=abs(b->notes[i].pos-pos)*2-b->notes[i].accent;
        if(cost<best){best=cost;idx=i;}
    }
    return idx;
}
static int res_variation(const ResLine*m,int pos,int fallback,int size,int span,int bell){
    const ResBar*b=res_ago(m,m->turn==2?2:1);
    if(!b->count || !m->turn)return fallback;
    int i=res_match(b,pos);
    const ResEvent e=b->notes[i];
    // A new syncopation outside the old phrase keeps its own articulation.
    if(abs(e.pos-pos)>40)return fallback;
    int d=e.degree;
    if(m->turn==1){
        if(pos>=144)d+=bell?-1:1;
    }else if(m->turn==2){
        // Move the opening up; answer the old shape in contrary motion.
        d=b->notes[0].degree+1-(d-b->notes[0].degree);
    }else if(pos>=184){
        // Lead back towards the nearest tonic without leaping a register.
        d=((d+size/2)/size)*size;
        if(d>=span)d-=size;
    }
    return res_reflect(d,span);
}
static int res_answer(const ResLine*peer,int pos,int fallback,int size,int high,int turn){
    const ResBar*b=res_ago(peer,1);
    if(!b->count)b=res_ago(peer,2);
    if(!b->count)return fallback;
    int i=res_match(b,pos);
    int first=b->notes[0].degree,delta=b->notes[i].degree-first;
    // Exchange the contour at a different scale degree. A short repeated
    // call has space for a step back to the tonic at the end of the reply.
    int origin=first%size+(high?1:-1);
    if(turn==2)delta=-delta;
    int d=origin+delta;
    if(pos>=192 && i==b->count-1 && d!=0)d+=d>0?-1:1;
    return res_reflect(d,size);
}

// Select a consonant scale note nearest to the responding line. On a
// shared downbeat prefer an open fifth. Some scales have none.
static int res_pair_pitch(ResPatch p,int call,int answer,int head){
    int size=res_sizes[p.scale],best=1000,pick=answer;
    for(int i=0;i<size;i++){
        int interval=(12+res_key(p,i)-res_key(p,call%size))%12;
        int clash=interval<3 || interval>9 || interval==6;
        int cost=24*clash+(head?abs(interval-7):abs(i-answer)*2+(interval!=7));
        if(cost<best){best=cost;pick=i;}
    }
    return pick;
}

// Diatonic functions for tonic, departure, preparation and return. Use
// the last bar's rhythm to choose the departure, once per bar for both
// parts. Whole-tone and five-note modes stay inside their own note set.
static int res_function(ResPatch p,unsigned turn,const ResLine*m){
    static const int functions[6][5]={
        {0,2,4,1,3},{0,4,1,2,3},{0,5,2,3,6},
        {0,5,3,1,4},{0,3,6,1,4},{0,1,3,4,5}
    };
    const int*row=functions[p.scale];
    const ResBar*last=res_ago(m,1);
    int moving=last->count>=4 && last->notes[last->count-1].pos>=160;
    switch(turn%4){
        case 1:return row[1+moving];
        case 2:return row[3];
        case 3:return row[4];
        default:return row[0];
    }
}
// Fit a third and a fifth to the scale. In particular, do not force a
// major second above the tonic of the major pentatonic scale.
static void res_voicing(ResLine*m,ResPatch p,int root,int upper,int out[3]){
    int size=res_sizes[p.scale],span=size*p.range;
    int intervals[3]={0,2,4};
    if(size==5){
        int best=100;
        for(int a=1;a<=2;a++)for(int b=a+1;b<=4;b++){
            int third=res_key(p,root+a)-res_key(p,root);
            int fifth=res_key(p,root+b)-res_key(p,root);
            int cost=abs(2*third-7)+2*abs(fifth-7)+(fifth-third<3?6:0);
            if(cost<best){best=cost;intervals[1]=a;intervals[2]=b;}
        }
    }
    // Enumerate the close inversions in the permitted register. Minimise
    // semitone travel for each voice, retaining shared notes if possible.
    int best=10000;
    for(int bass=0;bass<span;bass++){
        for(int inv=0;inv<3;inv++){
            if(bass%size!=(root+intervals[inv])%size)continue;
            int d[3],cost=0;
            for(int v=0;v<3;v++){
                int k=inv+v;
                d[v]=bass+intervals[k%3]-intervals[inv]+(k>=3?size:0);
                if(m->voiced){
                    int travel=abs(res_key(p,d[v])-res_key(p,m->voicing[v]));
                    cost+=travel*2+(travel!=0);
                }
            }
            if(d[2]>=span)continue;
            if(!m->voiced)cost=abs(bass-(upper && p.range>1 ? size-1:root));
            if(cost<best){best=cost;memcpy(out,d,sizeof d);}
        }
    }
    memcpy(m->voicing,out,sizeof m->voicing);
    m->voiced=1;
}
