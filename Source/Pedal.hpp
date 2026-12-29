#pragma once
// One instance of the same stereo processor used in the local Onward AU.
// No sample rearrangement or beat capture takes place in this path.
// Sprout retains its immediate dry signal. The pedal's wet converter, control
// rotation, detector, two sample memories and return filters run together.
struct Pedal {
    study::Panel p;
    std::unique_ptr<study::Instrument> unit;
    bool dirty=true,lock[2]{},kill=false,fault=false;
    int remain[2]{},tempo=0,taps=0;
    float dry=1,wet=0,meter=0,dryTarget=1;
    void prepare(){
        // Only called on construction or a stopped transport.
        p=study::Panel{};
        p.knobs[2]=p.knobs[3]=0;p.knobs[24]=1;p.knobs[16]=0;p.knobs[4]=125;
        if(!unit || unit->time() || fault) {
            try{unit=std::make_unique<study::Instrument>(rate,p);}
            catch(...){unit.reset();}
        }
        fault=!unit;dirty=true;tempo=0;taps=0;
        remain[0]=remain[1]=0;dry=1;wet=meter=0;
    }
    static float db(int v){return std::pow(10.f,v/20.f);}
    void read(const int* c){
        for(int i=0;i<28;i++){
            if(i==2||i==3||i==7||i==23||i==24)continue;
            p.knobs[i]=std::clamp(float(c[i]),spec[i].lo,spec[i].hi);
        }
        for(int i=0;i<14;i++){
            const auto& s=onward::performance::settings[i];
            p.options[i]=std::clamp(float(c[28+i]),s.lo,s.hi);
        }
        lock[0]=c[2];lock[1]=c[3];kill=c[24];
        p.manual=c[42]!=0;
        p.input=db(std::clamp(c[43],-36,12));
        p.freezeTrim=db(std::clamp(c[44],-36,0));
        p.output=db(int(p.knobs[25]));
        dirty=true;
    }
    bool active(int k)const noexcept {return p.knobs[2+k]>.5f;}
    Stereo process(float a,float b,int cut,int ice,bool bypass,int bpm10) noexcept{
        if(fault){dry=1;wet=0;return {};}
        if(tempo!=bpm10){tempo=bpm10;p.knobs[23]=std::clamp(bpm10*.1f,40.f,240.f);dirty=true;}
        for(int k=0;k<2;k++){
            int key=bypass?0:(k?ice:cut);
            if(bypass)remain[k]=0;
            else if(key&2){
                // A very short key press should still get one usable window.
                int div=study::division[int(p.knobs[5])];
                float ms=p.knobs[22]?60000.f*div/(24.f*p.knobs[23]):p.knobs[4];
                remain[k]=k?16800:std::clamp(int(48*(ms+135)),9500,56500);
                if(k==0)++taps;
            }
            bool on=(key&1)||remain[k]>0;
            if(remain[k]>0)--remain[k];
            if(active(k)!=on){p.knobs[2+k]=on;dirty=true;}
            if(key&2 && p.manual)unit->trigger(k!=0);
        }
        if(dirty){
            p.holdG=active(0)&&lock[0];p.holdF=active(1)&&lock[1];
            // Only one dry signal is allowed onto the output bus.
            p.knobs[24]=1;unit->set(p);dirty=false;
            dryTarget=1;
            if((active(0)||active(1)) && (kill || p.knobs[0]>50)){
                auto gain=p.knobs;gain[24]=kill;
                dryTarget=study::dryLevel(gain);
            }
        }
        bool on=active(0)||active(1);
        dry+=.006f*(dryTarget-dry);
        if(std::abs(dry-dryTarget)<.00001f)dry=dryTarget;
        bool tails=!bypass && p.options[onward::performance::trails];
        float wanted=(on||tails) && p.knobs[0]>0 ? 1.f:0.f;
        wet+=(wanted>wet?.012f:.0035f)*(wanted-wet);
        if(std::abs(wet-wanted)<.00001f)wet=wanted;
        Stereo x{};
        if(!unit->process(&a,&b,&x[0],&x[1],1)){
            fault=true;dry=1;wet=meter=0;return {};
        }
        x[0]*=wet;x[1]*=wet;
        meter=std::max(peak(x),meter*.99975f);
        return x;
    }
    int stage(int k)const noexcept{return fault ? -1:active(k) ? (meter>.00005f?(k?3:2):1):0;}
    int light()const noexcept{return std::min(100,int(meter*SPROUT_ONWARD_RETURN*400));}
};
