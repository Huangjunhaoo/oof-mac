#pragma once
// Original stereo-room design for a parallel send, 48 kHz. No sampled IR.
// One control moves from a tight drum room to a wider, longer stereo field.
// Reflection times stay fixed when the control moves. Only the diffuse late
// field drifts slightly. No pitch sweep or gain change on the direct signal.
typedef struct {
    float early[4096][2],line[8][4096],diff[2][3][512];
    float post[2][2][512],phase[4];
    float low[2],air[2],damp[8],dc[8],amount,fast,body,sideLow;
    unsigned t;
    int active;
} StereoRoom;
static void stereo_clear(StereoRoom*r){memset(r,0,sizeof *r);}
static inline float room_diffuse(StereoRoom*r,int c,float x){
    static const int span[2][3]={{113,257,421},{149,223,401}};
    for(int j=0;j<3;j++){
        float*delay=r->diff[c][j];
        float y=delay[(r->t-span[c][j])&511u]-.62f*x;
        delay[r->t&511u]=x+.62f*y;
        x=y;
    }
    return x;
}
// Two independent allpasses per side fill in later gaps between returns.
static inline float tail_diffuse(StereoRoom*r,int c,float x){
    static const unsigned span[2][2]={{197,439},{269,373}};
    for(int j=0;j<2;j++){
        float*line=r->post[c][j];
        float g=(j==c)?.56f:-.56f;
        float y=line[(r->t-span[c][j])&511u]-g*x;
        line[r->t&511u]=x+g*y;
        x=y;
    }
    return x;
}
// A few samples of continuous, slow movement on four of the eight paths.
// Linear interpolation is convex and cannot increase the feedback gain.
static inline float room_read(StereoRoom*r,int i,unsigned delay){
    unsigned t=r->t-delay;
    if(!(i&1))return r->line[i][t&4095u];
    static const float speed[4]={.173f,.279f,.213f,.129f};
    static const float depth[4]={6.4f,4.7f,7.1f,8.6f};
    int k=i>>1;
    float phi=r->phase[k]+speed[k]/48000.f;
    r->phase[k]=phi>=1.f?phi-1.f:phi;
    float f=2.f*fabsf(r->phase[k]-.5f);
    float pos=depth[k]*f*f*(3.f-2.f*f);
    unsigned a=(unsigned)pos;
    float first=r->line[i][(t-a)&4095u],next=r->line[i][(t-a-1u)&4095u];
    return first+(next-first)*(pos-a);
}
static inline void stereo_run(StereoRoom*r,float target,float l,float b,float*L,float*R){
    if(!target&&!r->active)return;
    if(!r->active){
        r->phase[0]=.09f;r->phase[1]=.31f;r->phase[2]=.61f;r->phase[3]=.83f;
        r->active=1;
    }
    r->amount+=(target-r->amount)*.0018f;
    if(target==0&&r->amount<.00001f){stereo_clear(r);return;}
    float size=r->amount;
    float color=size*(1.62f-.62f*size);
    // Let a new hit cut through the preceding tail. No compressor on dry.
    float level=fmaxf(fabsf(l),fabsf(b));
    r->fast+=(level>r->fast?.085f:.0019f)*(level-r->fast);
    r->body+=.00038f*(level-r->body);
    float hit=fmaxf(0.f,r->fast-2.4f*r->body);
    float duck=1.f-.31f*hit/(.15f+hit);
    unsigned t=r->t;
    float x[2]={l,b};
    for(int c=0;c<2;c++){
        r->low[c]+=.0168f*(x[c]-r->low[c]);
        r->air[c]+=.627f*(x[c]-r->low[c]-r->air[c]);
        r->early[t&4095u][c]=r->air[c];
    }
    static const unsigned tap[2][8]={{757,973,1259,1537,1891,2137,2489,2939},
                                     {853,1087,1171,1637,1777,2239,2593,2851}};
    static const float weights[8]={.45f,.33f,-.31f,.25f,-.21f,.17f,.125f,-.09f};
    float er[2]={0},u[2];
    for(unsigned c=0;c<2;c++){
        for(int j=0;j<8;j++)er[c]+=weights[j]*r->early[(t-tap[c][j])&4095u][c^(j&1)];
        float seed=.78f*er[c]+.46f*r->early[(t-809)&4095u][c]
                             -.28f*r->early[(t-1331)&4095u][1-c];
        u[c]=room_diffuse(r,c,seed);
    }
    static const int d[8]={1291,1559,1789,1999,2179,2459,2731,2969};
    // Mid-band RT60 anchors, 0.64 / 1.28 / 2.45 seconds before damping.
    // Each band's coefficient is 10^(-3*delay/(48000*RT60)).
    static const float decay[3][8]={
        {.748042f,.704294f,.668795f,.637948f,.612642f,.575259f,.541129f,.512931f},
        {.864894f,.839222f,.817799f,.798716f,.782715f,.758458f,.735615f,.716192f},
        {.926971f,.912493f,.900248f,.889212f,.879859f,.865507f,.851788f,.839963f}
    };
    int band=size>.5f;
    float amount=2.f*size-band;
    float v[8];
    for(int i=0;i<8;i++){
        float z=room_read(r,i,d[i]);
        float fb=decay[band][i]+amount*(decay[band+1][i]-decay[band][i]);
        r->damp[i]+=(.535f-.098f*size)*(z-r->damp[i]);
        r->dc[i]+=.0046f*(r->damp[i]-r->dc[i]);
        v[i]=(r->damp[i]-.65f*r->dc[i])*fb;
    }
    float lateL=v[0]+v[1]-v[2]+v[3]-v[4]-v[5]+v[6]-v[7];
    float lateR=v[0]-v[1]+v[2]+v[3]-v[4]+v[5]-v[6]-v[7];
    for(int h=1;h<8;h*=2)for(int i=0;i<8;i+=2*h)for(int k=i;k<i+h;k++){
        float a=v[k],b0=v[k+h];v[k]=a+b0;v[k+h]=a-b0;
    }
    static const int perm[8]={3,7,1,6,0,5,2,4};
    for(int i=0;i<8;i++){
        float feed=u[i&1]*(i&2?-.43f:.43f);
        float z=.35355339f*v[perm[i]]+feed;
        r->line[i][t&4095u]=fabsf(z)<1.e-18f ? 0.f:z;
    }
    // Dense early reflections first. The second half of the dial favours
    // the side component of the tail while retaining a mono-compatible centre.
    float early=.55f-.17f*size,late=(.25f+.14f*size)*duck;
    float a=early*(er[0]+.39f*u[0])+late*tail_diffuse(r,0,lateL);
    float b1=early*(er[1]+.39f*u[1])+late*tail_diffuse(r,1,lateR);
    // Keep a low drum centred when the return opens wide.
    r->sideLow+=.036f*(a-b1-r->sideLow);
    float mid=.5f*(a+b1),side=(.38f+.24f*size)*(a-b1-.58f*r->sideLow);
    *L=color*(mid+side);
    *R=color*(mid-side);
    r->t++;
}
