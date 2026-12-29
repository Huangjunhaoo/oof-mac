// Offline checks using only the same public step, seed and audio outputs as the UI.
#include "Sprout.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

enum { step=3000, bar=16, cycle=16+20, frames=(cycle+4)*step };
static float l[frames],r[frames],refL[frames],refR[frames];

static DSP *take(int size,int audible){
    DSP *d=sprout_new();assert(d);
    const int meters[]={0,(4<<8)|1,(5<<8)|5};
    sprout_meter_book(d,meters,3);
    for(int i=0;i<size;i++){
        float level=i%4 ? .06f+.016f*(i%7):.42f;
        if(i>=audible)level=0;
        for(int j=0;j<step;j++){
            l[j]=level*(j%(28+i)<14 ? 1.f:-1.f)*(step-j)/step;
            r[j]=l[j]*(.3f+.03f*i);
        }
        assert(sprout_add(d,l,r,step,48000,0));
    }
    sprout_set(d,0,2400);sprout_set(d,5,100);
    sprout_set(d,12,size);sprout_set(d,31,bar);
    sprout_prepare(d);
    return d;
}
static DSP *fixture(void){return take(bar,bar);}
static void start(DSP*d,int seed,int fill,int shuffle,int evolution,int lock){
    sprout_set(d,1,fill);sprout_set(d,2,shuffle);sprout_set(d,3,evolution);
    sprout_set(d,6,lock);sprout_set(d,8,seed);sprout_reset(d);
}
static int cell(DSP*d,int index){
    sprout_run(d,step,l,r);
    int clip=sprout_get(d,10);
    assert(sprout_get(d,9)==index);
    if(!index)assert(clip==0);
    return clip;
}
static int changes(DSP*d,int evolution,int lock){
    int prior[bar],total=0;
    start(d,5291,100,100,evolution,lock);
    for(int lap=0;lap<13;lap++){
        int seed=sprout_get(d,8);
        for(int j=0;j<bar;j++){
            int clip=cell(d,j);
            if(lap && clip!=prior[j])total++;
            prior[j]=clip;
            if(j || !lap || !evolution || lock)assert(sprout_get(d,8)==seed);
            else if(evolution==100)assert(sprout_get(d,8)!=seed);
            seed=sprout_get(d,8);
        }
    }
    return total;
}
static void render(DSP*d,int block){
    start(d,731,67,82,100,0);
    for(int i=0;i<frames;i+=block)
        sprout_run(d,frames-i<block ? frames-i:block,l+i,r+i);
}
static void conversation(DSP*a){
    DSP*b=fixture();
    sprout_pair(a,b);
    int replies=0,landings=0;
    for(int trial=1;trial<=6;trial++){
        start(b,31691*trial,100,72,50,0);
        start(a,91833*trial,100,72,50,0);
        int original[2][bar];
        for(int lap=0;lap<5;lap++)for(int j=0;j<bar;j++){
            int current=cell(a,j);int clips[]={current,sprout_get(b,10)};
            SproutCursor ca,cb;
            assert(sprout_cursor(a,(lap*bar+j)*step,&ca));
            assert(sprout_cursor(b,(lap*bar+j)*step,&cb));
            assert(ca.turn==(lap%4)+1 && cb.turn==ca.turn);
            if(!lap){for(int k=0;k<2;k++)original[k][j]=clips[k];continue;}
            int da=clips[0]!=original[0][j],db=clips[1]!=original[1][j];
            if(lap==4 || j<4)assert(!da && !db);
            if(lap==3)assert(!db);
            if(j>=12){
                if(lap==1){assert(!da);replies+=db;}
                if(lap==3)landings+=da;
            }
        }
    }
    assert(replies>0 && landings>0);
    sprout_pair(a,NULL);sprout_free(b);
    printf("PASS: pair trades endings B %d / A %d, cursor follows turns, fifth returns to first\n",replies,landings);
}
static void grouping(DSP*d){
    int varied[2]={0};
    for(int k=0;k<2;k++){
        // 2+2+3 and 3+2+2, with otherwise identical settings.
        int cut=k?10:8;
        sprout_meter(d,(1<<24)|(7<<8)|(k?41:21),0);
        for(int trial=1;trial<=5;trial++){
            start(d,trial*927681,100,82,40,0);
            int base[14];
            for(int lap=0;lap<=4;lap++)for(int j=0;j<14;j++){
                int at=cell(d,j);
                if(!lap)base[j]=at;
                if(lap==4)assert(at==base[j]);
                if(lap==3 && j>=cut)varied[k]+=at!=base[j];
            }
        }
    }
    sprout_meter(d,0,0);
    assert(varied[0] && varied[1]);
    puts("PASS: grouped 7/8 endings, protected downbeat, motif return");
}
static SproutCursor at_frame(DSP*d,int frame){
    SproutCursor c;
    assert(sprout_cursor(d,frame,&c));
    assert(c.tick==frame/step && c.frame==c.tick*step);
    return c;
}
static void gestures(DSP*a){
    // Compare and C can cover a reply or the return. Test both members
    // of the pair, since a temporary edit must not change who answers.
    DSP*b=fixture();
    sprout_pair(a,b);
    sprout_set(a,RouteMorph,RouteBoth);sprout_set(a,FXMorphAmount,100);
    enum { ticks=5*bar };
    uint64_t seeds[ticks][2];int changed=0;
    for(int pass=0;pass<3;pass++){
        start(b,31691,100,72,50,0);
        start(a,91833,100,72,50,0);
        for(int i=0;i<ticks;i++){
            int active=i>=bar-3 && i<4*bar+3;
            sprout_set(a,13,pass==1 && active);
            sprout_set(a,7,pass==2 && active?2:0);
            sprout_run(a,step,l,r);
            for(int k=0;k<2;k++){
                SproutCursor c=at_frame(k?b:a,i*step);
                assert(c.turn==1+i/bar%4 && c.turnStep==i%bar && c.turnLength==bar);
                if(!pass){
                    seeds[i][k]=c.seed;
                    if(i && c.seed!=seeds[i-1][k])changed++;
                }else assert(c.seed==seeds[i][k]);
            }
        }
    }
    assert(changed>0);
    sprout_set(a,6,1);sprout_set(b,6,1);
    for(int i=ticks;i<=ticks+bar;i++){
        sprout_run(a,step,l,r);
        for(int k=0;k<2;k++){
            SproutCursor c=at_frame(k?b:a,i*step);
            assert(c.seed==seeds[ticks-1][k] && !c.turn && !c.turnLength && !c.turnStep);
        }
    }
    sprout_pair(a,NULL);sprout_free(b);
    puts("PASS: compare and C follow the original A/B seed sequence across turns, Q freezes both");
}
static void turn_boundaries(DSP*d){
    // Request 3/4 during the second statement of 4+5. The change
    // commits at the next downbeat, not at request time or at 4+5 wrap.
    enum { change=5*cycle+bar, length=12, ticks=change+length+1 };
    sprout_meter_sequence(d,1u|(2u<<6),0);
    start(d,731,67,82,45,0);
    for(int i=0;i<ticks;i++){
        if(i==change-4)sprout_meter(d,(3<<8)|1,1);
        sprout_run(d,step,l,r);
    }
    // Query after pre-rendering. The final sample before each transition
    // must still report the previous step, length and turn.
    for(int i=0;i<ticks;i++){
        int n=i<change?cycle:length,at=i<change?i:i-change;
        int pulse=at%n;
        if(i<change && pulse>=bar)pulse-=bar;
        for(int edge=0;edge<2;edge++){
            SproutCursor c=at_frame(d,i*step+(edge?step-1:0));
            assert(c.pulse==pulse && c.turn==1+at/n%4);
            assert(c.turnStep==at%n && c.turnLength==n);
        }
    }
    sprout_meter(d,0,0);
    puts("PASS: 4+5 turn spans 36 steps, 4->1 wrap and live 3/4 change on exact output samples");
}
// In a 1:4 pair, the long fourth turn starts before the short
// sixteenth turn. Its silent last bar must not reserve that ending.
static void shared_end(void){
    for(int empty=0;empty<=1;empty++)for(int swap=0;swap<=1;swap++){
        DSP*shorter=fixture(),*longer=take(4*bar,(4-empty)*bar);
        DSP*a=swap?shorter:longer,*b=swap?longer:shorter;
        sprout_pair(a,b);
        start(b,31691,100,52,50,0);start(a,91833,100,52,50,0);
        for(int i=0;i<16;i++)sprout_run(a,bar*step,l,r);
        // Bits 25..30 select the ending. Middle-region developments
        // are allowed and independent of this handoff.
        for(int k=0;k<2;k++){
            DSP*lane=k?longer:shorter;
            int base=at_frame(lane,0).seed;
            int end=at_frame(lane,16*bar*step-1).seed;
            assert(((base>>25)!=(end>>25))==(k!=empty));
        }
        sprout_pair(a,NULL);sprout_free(a);sprout_free(b);
    }
    puts("PASS: 1:4 shared ending yields when the long take ends in silence, on either lane");
}
int main(void){
    DSP*d=fixture();
    assert(changes(d,0,0)==0 && changes(d,100,1)==0);
    int slow=changes(d,30,0),fast=changes(d,100,0);
    assert(slow>0 && slow*2<fast);
    int jumps=0,rests=0;
    for(int seed=1;seed<=8;seed++){
        int a[bar],mask[bar];
        start(d,seed*901,100,71,0,0);
        for(int j=0;j<bar;j++)a[j]=cell(d,j);
        start(d,seed*901,100,72,0,0);
        for(int j=0;j<bar;j++)jumps+=cell(d,j)!=a[j];
        start(d,seed*901,41,0,0,0);
        for(int j=0;j<bar;j++){mask[j]=cell(d,j)>=0;rests+=!mask[j];}
        start(d,seed*901,41,100,0,0);
        for(int j=0;j<bar;j++)assert((cell(d,j)>=0)==mask[j]);
    }
    assert(jumps<bar && rests>0);
    conversation(d);grouping(d);gestures(d);turn_boundaries(d);shared_end();
    sprout_meter_sequence(d,1u|(2u<<6),0);
    start(d,731,67,82,100,0);
    for(int i=0;i<cycle;i++){
        cell(d,i<bar?i:i-bar);
        assert(sprout_meter_position(d)==(i>=bar) && sprout_get(d,8)==731);
    }
    cell(d,0);
    assert(sprout_meter_position(d)==0 && sprout_get(d,8)!=731);
    render(d,127);
    memcpy(refL,l,sizeof l);memcpy(refR,r,sizeof r);
    render(d,509);
    assert(!memcmp(refL,l,sizeof l) && !memcmp(refR,r,sizeof r));
    sprout_free(d);
    printf("PASS: evolution 30/100 changed %d/%d cells, Q and zero repeat, 71->72 changed %d/128, density mask, 4+5 wrap, block independence\n",slow,fast,jumps);
}
