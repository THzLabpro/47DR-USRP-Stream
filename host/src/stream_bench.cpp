#include "usrp47dr_stream.h"
#include "stream_protocol.hpp"
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <complex>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <immintrin.h>
#include <limits>
#include <string>
#include <thread>
#include <vector>
using Clock=std::chrono::steady_clock;
constexpr double PI=3.14159265358979323846;
struct CpuRecord {LARGE_INTEGER idle,kernel,user,dpc,interrupt;ULONG count;};
static void print_cpu(bool prime=false) {
    using Query=LONG(WINAPI*)(ULONG,PVOID,ULONG,PULONG);
    static Query query=[] {
        Query result=nullptr;
        auto address=GetProcAddress(GetModuleHandleA("ntdll.dll"),"NtQuerySystemInformation");
        static_assert(sizeof(result)==sizeof(address),"Windows function pointer size");
        std::memcpy(&result,&address,sizeof(result));return result;
    }();
    SYSTEM_INFO info{};GetSystemInfo(&info);std::vector<CpuRecord> cur(info.dwNumberOfProcessors);
    static std::vector<CpuRecord> prev;
    if(!prime)std::printf(" cpu_percent=[");
    if(query&&query(8,cur.data(),ULONG(cur.size()*sizeof(CpuRecord)),nullptr)>=0) {
        for(size_t i=0;i<cur.size();++i) {
            double busy=0;
            if(prev.size()==cur.size()) {
                auto total=cur[i].kernel.QuadPart-prev[i].kernel.QuadPart+cur[i].user.QuadPart-prev[i].user.QuadPart;
                auto idle=cur[i].idle.QuadPart-prev[i].idle.QuadPart;
                if(total>0)busy=100.0*(1-double(idle)/double(total));
            }
            if(!prime)std::printf("%s%.1f",i?",":"",busy);
        }
        prev=std::move(cur);
    }
    if(!prime)std::printf("]");
}
// SC16 pairs are little-endian on Windows x64. Fixed-size memcpy permits
// unaligned and alias-safe 64-bit loads/stores. Independent words overlap
// the two SplitMix multiplications without changing the pattern after gaps.
template<bool prbs,bool verify>
__attribute__((optimize("O3,unroll-loops")))
static uint64_t pattern(void *data,uint64_t seq,uint32_t n) {
    auto p=static_cast<uint8_t*>(data);
    uint64_t errors=0;
    for(uint32_t i=0;i<n/2;++i) {
        uint64_t index=seq/2+i,expected=prbs?u47::prbs_word(index):index;
        if constexpr(verify) {
            uint64_t actual;
            std::memcpy(&actual,p+8*i,8);
            errors+=actual!=expected;
        } else std::memcpy(p+8*i,&expected,8);
    }
    return errors;
}

// Keep all samples and all adjacent products, including the packet boundary.
// For the rare -32768 input fall back to scalar math (pmaddwd overflow
// and negating INT16_MIN). Each of the 32 bins holds at most 64 samples.
__attribute__((target("avx2")))
static bool fold_tone(const int16_t *p,uint32_t n,uint64_t seq,const std::complex<double> *table,
                      std::complex<double> step,std::complex<double>& corr,std::complex<double>& image,
                      std::complex<double>& adjacent,double& power,double& phase_max,double& ratio,
                      std::complex<double>& previous,bool contiguous,int& peak_code,bool& zero_sample) {
    const auto minval=_mm256_set1_epi16(INT16_MIN);
    auto clips=_mm256_setzero_si256(),maximum=clips,zeros=clips;
    for(uint32_t i=0;i<n;i+=8) {
        auto v=_mm256_loadu_si256((const __m256i*)(p+2*i));
        clips=_mm256_or_si256(clips,_mm256_cmpeq_epi16(minval,v));
        maximum=_mm256_max_epi16(maximum,_mm256_abs_epi16(v));
        zeros=_mm256_or_si256(zeros,_mm256_cmpeq_epi32(v,_mm256_setzero_si256()));
    }
    zero_sample|=_mm256_movemask_epi8(zeros)!=0;
    alignas(32) int16_t peaks[16];_mm256_store_si256((__m256i*)peaks,maximum);
    peak_code=std::max(peak_code,int(*std::max_element(peaks,peaks+16)));
    if(_mm256_movemask_epi8(clips))return false;
    __m256i sums[8]={};
    auto energy=_mm256_setzero_si256(),dot=energy,cross=energy;
    const auto cs=_mm256_set1_pd(step.real()),sn=_mm256_set1_pd(step.imag());
    const auto sign_mask=_mm256_set1_pd(-0.0);
    const auto zero=_mm256_setzero_pd();
    auto peak=_mm256_set1_pd(ratio);
    // Once a step reaches the negative half plane only smaller |Im/Re|
    // there can increase the maximum angle. This also handles noisy gaps
    // without calling atan2 for every zero-filled or unrelated pair.
    double negative_min=std::numeric_limits<double>::infinity();
    auto phase=[&](__m128i d,__m128i c) __attribute__((target("avx2"))) {
        if(phase_max>=PI)return;
        auto a=_mm256_cvtepi32_pd(d),b=_mm256_cvtepi32_pd(c);
        auto re=_mm256_sub_pd(_mm256_mul_pd(a,cs),_mm256_mul_pd(b,sn));
        auto im=_mm256_andnot_pd(sign_mask,_mm256_add_pd(_mm256_mul_pd(a,sn),_mm256_mul_pd(b,cs)));
        auto negative=_mm256_cmp_pd(re,zero,_CMP_LT_OQ);
        if(_mm256_movemask_pd(negative)) {
            auto denom=_mm256_blendv_pd(_mm256_set1_pd(1),_mm256_sub_pd(zero,re),negative);
            auto candidate=_mm256_and_pd(negative,_mm256_cmp_pd(im,_mm256_mul_pd(denom,
                                                    _mm256_set1_pd(negative_min)),_CMP_LT_OQ));
            if(_mm256_movemask_pd(candidate)) {
                alignas(32) double x[4],y[4];
                _mm256_store_pd(x,re);_mm256_store_pd(y,im);
                for(int k=0;k<4;++k)if(x[k]<0&&y[k]/(-x[k])<negative_min) {
                    negative_min=y[k]/(-x[k]);
                    phase_max=std::max(phase_max,std::atan2(y[k],x[k]));
                }
            }
        }
        if(phase_max>=PI/2)return;
        if(_mm256_movemask_pd(_mm256_cmp_pd(im,_mm256_mul_pd(re,peak),_CMP_GT_OQ))) {
            alignas(32) double x[4],y[4];
            _mm256_store_pd(x,re);_mm256_store_pd(y,im);
            for(int k=0;k<4;++k) {
                if(x[k]>0)ratio=std::max(ratio,y[k]/x[k]);
                else if(x[k]==0&&y[k]>0)phase_max=PI/2;
            }
            peak=_mm256_set1_pd(ratio);
        }
    };
    auto accumulate=[](__m256i &sum,__m256i x) __attribute__((target("avx2"))) {
        sum=_mm256_add_epi64(sum,_mm256_add_epi64(_mm256_cvtepi32_epi64(_mm256_castsi256_si128(x)),
                                                   _mm256_cvtepi32_epi64(_mm256_extracti128_si256(x,1))));
    };
    alignas(32) int16_t first[16]={};
    if(contiguous) {first[0]=int16_t(previous.real());first[1]=int16_t(previous.imag());}
    if(first[0]==INT16_MIN||first[1]==INT16_MIN)return false;
    std::memcpy(first+2,p,28);
    auto signs=_mm256_set1_epi32(0x0001ffff);
    for(uint32_t j=0;j<n;j+=8) {
        auto v=_mm256_loadu_si256((const __m256i*)(p+2*j));
        auto prev=_mm256_loadu_si256((const __m256i*)(j?p+2*j-2:first));
        auto slot=sums+((j&31)/4);
        slot[0]=_mm256_add_epi32(slot[0],_mm256_cvtepi16_epi32(_mm256_castsi256_si128(v)));
        slot[1]=_mm256_add_epi32(slot[1],_mm256_cvtepi16_epi32(_mm256_extracti128_si256(v,1)));
        auto swap=_mm256_or_si256(_mm256_srli_epi32(prev,16),_mm256_slli_epi32(prev,16));
        auto d=_mm256_madd_epi16(v,prev),c=_mm256_madd_epi16(v,_mm256_sign_epi16(swap,signs));
        accumulate(energy,_mm256_madd_epi16(v,v));accumulate(dot,d);accumulate(cross,c);
        phase(_mm256_castsi256_si128(d),_mm256_castsi256_si128(c));
        phase(_mm256_extracti128_si256(d,1),_mm256_extracti128_si256(c,1));
    }
    auto sum=[](__m256i x) __attribute__((target("avx2"))) {
        alignas(32) int64_t a[4];_mm256_store_si256((__m256i*)a,x);return double(a[0]+a[1]+a[2]+a[3]);
    };
    power+=sum(energy);
    adjacent+=std::complex<double>(sum(dot),sum(cross));
    int32_t bins[64];std::memcpy(bins,sums,sizeof(bins));
    for(unsigned k=0;k<32;++k) {
        std::complex<double> z(bins[2*k],bins[2*k+1]);
        auto ref=table[(seq+k)&31];
        corr+=z*std::conj(ref);image+=z*ref;
    }
    previous={double(p[2*n-2]),double(p[2*n-1])};
    return true;
}
static void wait_for_work(uint32_t& spins) {
    if(spins<128) {++spins;_mm_pause();}
    else {spins=0;SwitchToThread();}
}
struct ToneStats {
    uint64_t count=0,end=0,pairs=0;
    int peak=0;
    bool zero=false;
    double power=0,phase=0,ratio=0;
    std::complex<double> corr{},image{},adjacent{},prev{};
    double max_phase() const {return std::max(phase,std::atan(ratio));}
};
static bool bind_cpu(int cpu) {
    return cpu<0||SetThreadAffinityMask(GetCurrentThread(),DWORD_PTR(1)<<cpu);
}
static void metric(const char *key,double value) {
    std::printf(",\"%s\":",key);
    if(std::isfinite(value))std::printf("%.14g",value);
    else std::printf("null");
}
int main(int argc,char **argv) {
    std::string mode="counter",ip="127.0.0.1";uint16_t port=9102;
    double seconds=10,rate=0,tone=0.03125;uint64_t limit=0,buffer_bytes=128*1024*1024;uint32_t queues=4096;
    bool allow_faults=false,continuous=false,wide=false;
    double tx_gbps=-1;
    int tx_cpu=-1,rx_cpu=-1,producer_cpu=-1,consumer_cpu=-1,amplitude=6000;
    bool tx_only=false,rx_only=false;
    constexpr uint64_t settle=131072;
    for(int i=1;i<argc;++i) {
        std::string a=argv[i];
        if(a=="--tx-only"){tx_only=true;continue;}
        if(a=="--rx-only"){rx_only=true;continue;}
        if(a=="--wide"){wide=true;continue;}
        if(a=="--allow-faults"){allow_faults=true;continue;}
        if(a=="--continuous"){continuous=true;continue;}
        if(i+1>=argc){std::fprintf(stderr,"Missing option value\n");return 2;}
        const char *v=argv[++i];
        if(a=="--mode")mode=v;else if(a=="--ip")ip=v;
        else if(a=="--tx-cpu"||a=="--rx-cpu") {
            char *end=nullptr;long cpu=std::strtol(v,&end,10);
            DWORD_PTR process=0,system=0;
            if(end==v||*end||cpu< -1||cpu>=long(sizeof(DWORD_PTR)*8)||
               !GetProcessAffinityMask(GetCurrentProcess(),&process,&system)||
               (cpu>=0&&!(process&(DWORD_PTR(1)<<cpu))))return 2;
            (a=="--tx-cpu"?tx_cpu:rx_cpu)=int(cpu);
        }
        else if(a=="--port")port=uint16_t(std::stoul(v));
        else if(a=="--seconds")seconds=std::stod(v);
        else if(a=="--tx-gbps")tx_gbps=std::stod(v);
        else if(a=="--rate")rate=std::stod(v);
        else if(a=="--samples")limit=std::stoull(v);
        else if(a=="--queues")queues=uint32_t(std::stoul(v));
        else if(a=="--buffer-bytes")buffer_bytes=std::stoull(v);
        else if(a=="--amplitude")amplitude=std::stoi(v);
        else if(a=="--tone")tone=std::stod(v);else return 2;
    }
    if((mode!="counter"&&mode!="prbs"&&mode!="tone")||seconds<=0||rate<0||std::abs(tone)>=0.5||limit%2040||
       (continuous&&limit)||amplitude<1||amplitude>8191||!std::isfinite(tone)||
       ((rx_only||tx_only)&&(!continuous||rx_only==tx_only))||
       (tx_cpu>=0&&tx_cpu==rx_cpu))return 2;
    if(tx_cpu>=0||rx_cpu>=0) {
        DWORD_PTR available=0,system=0;
        if(!GetProcessAffinityMask(GetCurrentProcess(),&available,&system))return 2;
        for(int cpu:{tx_cpu,rx_cpu})if(cpu>=0)available&=~(DWORD_PTR(1)<<cpu);
        // Prefer distinct physical cores. On the four-core PC1 this uses
        // CPU 1 as a last dedicated core, leaving CPU 0 available for RSS.
        DWORD bytes=0;
        GetLogicalProcessorInformation(nullptr,&bytes);
        std::vector<SYSTEM_LOGICAL_PROCESSOR_INFORMATION> topology(bytes/sizeof(SYSTEM_LOGICAL_PROCESSOR_INFORMATION));
        if(!bytes||!GetLogicalProcessorInformation(topology.data(),&bytes))return 2;
        DWORD_PTR dedicated=available;
        auto reserve=[&](DWORD_PTR mask) {
            for(const auto& entry:topology)
                if(entry.Relationship==RelationProcessorCore&&(entry.ProcessorMask&mask))
                    dedicated&=~entry.ProcessorMask;
        };
        if(tx_cpu>=0)reserve(DWORD_PTR(1)<<tx_cpu);
        if(rx_cpu>=0)reserve(DWORD_PTR(1)<<rx_cpu);
        auto choose=[&] {
            for(auto mask:{dedicated,available}) {
                for(int i=2;i<int(8*sizeof(available))+2;++i) {
                    int cpu=i<int(8*sizeof(available))?i:int(8*sizeof(available))+1-i;
                    auto bit=DWORD_PTR(1)<<cpu;
                    if(mask&bit) {
                        available&=~bit;reserve(bit);return cpu;
                    }
                }
            }
            return -1;
        };
        consumer_cpu=choose();
        if(!rx_only)producer_cpu=choose();
        if(consumer_cpu<0||(!rx_only&&producer_cpu<0))return 2;
    }
    std::complex<double> tone_table[32];int16_t tone_sc16[64];
    const bool periodic_tone=std::remainder(tone*32.0,1.0)==0.0;
    for(unsigned j=0;j<32;++j) {
        double phase=2*PI*std::remainder(double(j)*tone,1.0);
        tone_table[j]=std::polar(1.0,phase);
        tone_sc16[2*j]=int16_t(std::lrint(amplitude*std::cos(phase))*4);
        tone_sc16[2*j+1]=int16_t(std::lrint(amplitude*std::sin(phase))*4);
    }
    const auto step_reference=std::polar(1.0,-2*PI*tone);
    // Reuse the exact SC16 waveform and the statistics of one full period.
    // Only fold periods whose entire payload has matched byte for byte.
    int16_t reference[2*(2040+32)];
    std::complex<double> period_corr{},period_image{},period_adjacent{};
    double period_power=0,period_phase=0;
    for(unsigned j=0;j<2040+32;++j) {
        reference[2*j]=tone_sc16[2*(j%32)];reference[2*j+1]=tone_sc16[2*(j%32)+1];
        if(j<32) {
            std::complex<double> z(reference[2*j],reference[2*j+1]);
            unsigned k=(j+31)%32;
            std::complex<double> prev(tone_sc16[2*k],tone_sc16[2*k+1]);
            auto v=z*std::conj(prev);
            period_corr+=z*std::conj(tone_table[j]);period_image+=z*tone_table[j];
            period_adjacent+=v;period_power+=std::norm(z);
            period_phase=std::max(period_phase,std::abs(std::arg(v*step_reference)));
        }
    }
    u47_config c{};u47_default_config(&c);c.peer_ip=ip.c_str();c.peer_port=port;c.queue_blocks=queues;
    c.tx_cpu=tx_cpu;c.rx_cpu=rx_cpu;
    const bool use_avx2=__builtin_cpu_supports("avx2");
    const bool prbs=mode=="prbs";
    print_cpu(true);
    c.target_buffer_bytes=buffer_bytes;u47_session *s=nullptr;
    if(u47_open_paced(&c,&s,wide,tx_gbps)){std::fprintf(stderr,"open failed\n");return 2;}
    if(!bind_cpu(consumer_cpu)){u47_close(s);return 2;}
    std::printf("AFFINITY consumer=%d producer=%d\n",consumer_cpu,producer_cpu);
    std::atomic<bool> producing{true},bind_failed{false};std::atomic<uint64_t> committed{0};auto begin=Clock::now();
    std::thread producer;
    if(!rx_only)producer=std::thread([&] {
        if(!bind_cpu(producer_cpu)){bind_failed=true;return;}
        uint64_t seq=0;auto oscillator=std::complex<double>(1.0,0.0);
        const auto generator_step=std::polar(1.0,2*PI*tone);
        while(producing) {
            if(limit&&seq+2040>limit)break;
            // At high rates let the DLL pace a small batch on the wire.
            if(rate>0&&(rate<100e6||(seq/2040)%8==0)) {
                const auto rate_offset=std::chrono::duration_cast<Clock::duration>(std::chrono::duration<double>(double(seq)/rate));
                const auto rate_deadline=begin+rate_offset;
                while(producing&&Clock::now()<rate_deadline)_mm_pause();
                if(!producing)break;
            }
            u47_block b{};int r=u47_acquire_tx_block(s,&b);
            if(r==U47_AGAIN){static thread_local uint32_t spins=0;wait_for_work(spins);continue;}
            if(r)break;
            if(mode=="tone") {
                auto *p=static_cast<int16_t*>(b.data);
                if(periodic_tone) {
                    std::memcpy(p,reference+2*(seq&31u),2040*4);
                } else {
                    for(uint32_t j=0;j<2040;++j) {
                        p[j*2]=int16_t(std::lrint(amplitude*oscillator.real())*4);
                        p[j*2+1]=int16_t(std::lrint(amplitude*oscillator.imag())*4);
                        oscillator*=generator_step;
                    }
                    double magnitude=std::abs(oscillator);if(magnitude>0)oscillator/=magnitude;
                }
            } else {
                if(prbs)pattern<true,false>(b.data,seq,2040);
                else pattern<false,false>(b.data,seq,2040);
            }
            b.nsamples=2040;if(u47_commit_tx_block(s,&b))break;
            seq+=2040;committed.store(seq,std::memory_order_release);
        }
    });
    uint64_t compared=0,errors=0,tx_start=0;
    ToneStats prefix,steady,original;
    bool reverse=false;
    auto analyze=[&](ToneStats& t,const int16_t *p,uint32_t n,uint64_t seq,bool inverted) {
        if(!n)return;
        bool contiguous=t.count&&seq==t.end;
        t.count+=n;t.pairs+=n-1+unsigned(contiguous);t.end=seq+n;
        const auto step=inverted?std::conj(step_reference):step_reference;
        const bool exact=periodic_tone&&!inverted&&!std::memcmp(p,reference+2*(seq&31u),n*4);
        if(!exact&&periodic_tone&&use_avx2&&n%8==0&&fold_tone(p,n,seq,tone_table,step,
           t.corr,t.image,t.adjacent,t.power,t.phase,t.ratio,t.prev,contiguous,t.peak,t.zero))return;
        auto osc=std::polar(1.0,2*PI*std::remainder(double(seq)*tone,1.0));
        for(uint32_t j=0;j<n;++j) {
            if(exact&&j==1&&n>32) {
                unsigned periods=(n-1)/32;
                t.corr+=double(periods)*period_corr;t.image+=double(periods)*period_image;
                t.power+=periods*period_power;t.adjacent+=double(periods)*period_adjacent;
                t.phase=std::max(t.phase,period_phase);t.peak=std::max(t.peak,4*amplitude);
                j+=periods*32;
                if(j==n)break;
            }
            if(periodic_tone)osc=tone_table[(seq+j)&31u];
            std::complex<double> z(p[2*j],p[2*j+1]);
            t.peak=std::max({t.peak,std::abs(int(p[2*j])),std::abs(int(p[2*j+1]))});
            t.zero|=std::norm(z)==0;
            t.corr+=z*std::conj(osc);t.image+=z*osc;t.power+=std::norm(z);
            if(contiguous||j) {
                auto v=z*std::conj(t.prev);t.adjacent+=v;auto error=v*step;
                if(error.real()>0)t.ratio=std::max(t.ratio,std::abs(error.imag()/error.real()));
                else t.phase=std::max(t.phase,std::abs(std::arg(error)));
            }
            t.prev=z;
            if(!periodic_tone)osc*=std::conj(step_reference);
        }
    };
    bool draining=false,drain_timeout=false,measurement_started=false;
    uint32_t observed_status=0;u47_stats final_stats{};
    auto measurement_start=Clock::now(),measurement_end=measurement_start,drain_begin=measurement_start;
    auto last_rx_activity=begin,last_credit_activity=begin;
    auto max_stall=std::chrono::duration<double>::zero();
    auto next_stats=begin;
    uint64_t last_consumed=0;auto next_report=begin+std::chrono::seconds(1);
    while(true) {
        auto now=Clock::now();
        if(bind_failed){measurement_end=now;break;}
        if(!draining&&continuous&&measurement_started&&std::chrono::duration<double>(now-measurement_start).count()>=seconds) {
            measurement_end=now;break;
        }
        if(continuous&&!measurement_started&&std::chrono::duration<double>(now-begin).count()>seconds+3.0) {
            measurement_end=now;break;
        }
        if(!continuous&&!draining&&(std::chrono::duration<double>(now-begin).count()>=seconds||(limit&&compared>=limit))) {
            producing=false;producer.join();draining=true;drain_begin=Clock::now();
        }
        if(draining&&compared>=committed.load(std::memory_order_acquire)) {
            u47_get_stats(s,&final_stats);if(final_stats.consumed_samples>=committed.load(std::memory_order_acquire))break;
        }
        if(draining&&Clock::now()-drain_begin>std::chrono::seconds(5)){drain_timeout=true;break;}
        u47_block b{};int r=u47_acquire_rx_block(s,&b);
        if(!r) {
            now=Clock::now();if(!tx_only&&!measurement_started&&continuous){measurement_started=true;measurement_start=now;last_rx_activity=now;last_credit_activity=now;}
            observed_status|=b.status&7u;
            if(rx_only) {
                // Capture transport only. No transmitted reference exists.
            } else if(mode=="tone") {
                auto *p=static_cast<int16_t*>(b.data);
                uint32_t skip=b.sample_seq<settle?uint32_t(std::min<uint64_t>(b.nsamples,settle-b.sample_seq)):0;
                analyze(prefix,p,skip,b.sample_seq,false);
                p+=2*skip;
                auto n=b.nsamples-skip;
                auto seq=b.sample_seq+skip;
                if(n&&!steady.count) {
                    // Lock direction once. Never re-fit a packet or a ring boundary.
                    double cross=0;
                    for(uint32_t j=1;j<n;++j)
                        cross+=double(p[2*j+1])*p[2*j-2]-double(p[2*j])*p[2*j-1];
                    reverse=cross*tone<0;
                    original=prefix;
                    if(!reverse&&prefix.count&&prefix.end==seq) {
                        auto v=std::complex<double>(p[0],p[1])*std::conj(prefix.prev);
                        prefix.adjacent+=v;
                        prefix.phase=std::max(prefix.phase,std::abs(std::arg(v*step_reference)));
                    }
                }
                analyze(steady,p,n,seq,reverse);
                if(reverse)analyze(original,p,n,seq,false);
            } else {
                if((b.sample_seq&1)||(b.nsamples&1))++errors;
                errors+=prbs?pattern<true,true>(b.data,b.sample_seq,b.nsamples):
                             pattern<false,true>(b.data,b.sample_seq,b.nsamples);
            }
            compared+=b.nsamples;u47_release_rx_block(s);last_rx_activity=now;
        }
        if(now<next_stats && now<next_report) {
            if(r==U47_AGAIN)_mm_pause();
            continue;
        }
        u47_get_stats(s,&final_stats);now=Clock::now();
        next_stats=now+std::chrono::microseconds(250);
        if(tx_only&&!measurement_started&&final_stats.consumed_samples) {
            measurement_started=true;measurement_start=now;tx_start=final_stats.consumed_samples;
        }
        if(final_stats.consumed_samples>last_consumed) {last_consumed=final_stats.consumed_samples;last_credit_activity=now;}
        if(measurement_started) {
            auto rx_idle=std::chrono::duration<double>(now-last_rx_activity);
            auto credit_idle=std::chrono::duration<double>(now-last_credit_activity);
            if(!tx_only&&rx_idle>max_stall)max_stall=rx_idle;
            if(!rx_only&&credit_idle>max_stall)max_stall=credit_idle;
        }
        if(now>=next_report) {
            std::printf("TELEMETRY seconds=%.3f compared=%llu consumed=%llu tx_queue=%llu rx_queue=%llu",
                std::chrono::duration<double>(now-begin).count(),(unsigned long long)compared,
                (unsigned long long)final_stats.consumed_samples,(unsigned long long)final_stats.tx_queue_blocks,
                (unsigned long long)final_stats.rx_queue_blocks);
            std::printf(" ddr_bytes=%llu underflow=%u overflow=%u seq_err=%u",
                (unsigned long long)final_stats.ddr_level_bytes,final_stats.underflow_cnt,final_stats.overflow_cnt,final_stats.seq_err_cnt);
            MEMORYSTATUSEX mem{};mem.dwLength=sizeof(mem);
            if(GlobalMemoryStatusEx(&mem))std::printf(" available_bytes=%llu",mem.ullAvailPhys);
            print_cpu();std::printf("\n");std::fflush(stdout);next_report+=std::chrono::seconds(1);
        }
        if(r==U47_AGAIN)SwitchToThread();
    }
    if(continuous)u47_get_stats(s,&final_stats);
    producing=false;if(producer.joinable())producer.join();
    if(!continuous){u47_get_stats(s,&final_stats);measurement_end=Clock::now();}
    if(measurement_started) {
        auto rx_idle=std::chrono::duration<double>(measurement_end-last_rx_activity);
        auto credit_idle=std::chrono::duration<double>(measurement_end-last_credit_activity);
        if(!tx_only&&rx_idle>max_stall)max_stall=rx_idle;
        if(!rx_only&&credit_idle>max_stall)max_stall=credit_idle;
    }
    const double measured_seconds=continuous&&measurement_started?std::chrono::duration<double>(measurement_end-measurement_start).count():
        std::chrono::duration<double>(measurement_end-begin).count();
    const uint64_t measured=tx_only?final_stats.consumed_samples-tx_start:compared;
    const double achieved_sps=measured_seconds>0?double(measured)/measured_seconds:0;
    const uint64_t outstanding=final_stats.tx_samples>=final_stats.consumed_samples?final_stats.tx_samples-final_stats.consumed_samples:UINT64_MAX;
    const uint64_t outstanding_limit=buffer_bytes/4+2040;
    const bool rate_ok=rate<=0||achieved_sps>=rate*0.90;
    const bool clean=!drain_timeout&&(continuous||compared==committed.load())&&measured>0&&errors==0&&!bind_failed&&
        (!continuous||measurement_started)&&(!tx_only||!compared)&&(!rx_only||!final_stats.tx_samples)&&
        observed_status==0&&final_stats.host_queue_drops==0&&final_stats.rx_sequence_gaps==0&&
        final_stats.malformed_packets==0&&final_stats.underflow_cnt==0&&final_stats.overflow_cnt==0&&
        final_stats.seq_err_cnt==0&&!(final_stats.status&(U47_STATUS_STALLED|U47_STATUS_CREDIT_TIMEOUT))&&
        (!continuous||max_stall<std::chrono::milliseconds(500))&&rate_ok&&outstanding<=outstanding_limit&&(!limit||compared==limit);
    if(!reverse) {
        original=prefix;
        original.count+=steady.count;original.power+=steady.power;
        original.corr+=steady.corr;original.image+=steady.image;original.adjacent+=steady.adjacent;
        original.phase=std::max(original.phase,steady.max_phase());
    }
    auto db=[](double a,double b){return a>0?10*std::log10(a/std::max(1e-20,b)):NAN;};
    auto sinad=[&](const ToneStats& t) {
        double signal=t.count?std::norm(t.corr)/double(t.count):0;
        return db(signal,t.power-signal);
    };
    auto irr=[&](const ToneStats& t){return db(std::norm(t.corr),std::norm(t.image));};
    if(reverse)std::swap(steady.corr,steady.image);
    const bool tone_rx=mode=="tone"&&!tx_only&&!rx_only;
    if(tone_rx)std::printf("TONE sinad_db=%.6f image_rejection_db=%.6f measured_cycles_per_sample=%.12f max_phase_step_error_rad=%.9f\n",
        sinad(original),irr(original),std::arg(original.adjacent)/(2*PI),original.max_phase());
    std::printf("RESULT {\"pass\":%s,\"mode\":\"%s\",\"measurement\":\"%s\",\"samples_compared\":%llu,\"mismatch_words\":%llu,\"tx_samples\":%llu,\"rx_samples\":%llu,\"consumed_samples\":%llu,\"outstanding_samples\":%llu,\"host_queue_drops\":%llu,\"rx_sequence_gaps\":%llu,\"malformed\":%llu,\"underflow\":%u,\"overflow\":%u,\"seq_err\":%u,\"observed_status\":%u,\"status\":%u,\"measured_seconds\":%.6f,\"achieved_sps\":%.3f,\"max_stall_ms\":%.3f,\"evidence\":\"%s\"",
        clean?"true":"false",mode.c_str(),continuous?"continuous_window":"finite_drain",(unsigned long long)compared,(unsigned long long)errors,
        (unsigned long long)final_stats.tx_samples,(unsigned long long)final_stats.rx_samples,(unsigned long long)final_stats.consumed_samples,
        (unsigned long long)outstanding,(unsigned long long)final_stats.host_queue_drops,(unsigned long long)final_stats.rx_sequence_gaps,
        (unsigned long long)final_stats.malformed_packets,final_stats.underflow_cnt,final_stats.overflow_cnt,final_stats.seq_err_cnt,
        observed_status,final_stats.status,measured_seconds,achieved_sps,max_stall.count()*1000.0,
        ip=="127.0.0.1"?"localhost_protocol_simulator":"remote_udp_peer_unverified");
    std::printf(",\"direction\":\"%s\",\"measured_samples\":%llu",tx_only?"tx":rx_only?"rx":"duplex",
                (unsigned long long)measured);
    if(tone_rx) {
        metric("sinad_db",sinad(original));metric("image_rejection_db",irr(original));
        metric("measured_cycles_per_sample",std::arg(original.adjacent)/(2*PI));
        metric("max_phase_step_error_rad",original.max_phase());
        metric("rx_peak_code",std::max(prefix.peak,steady.peak));
        metric("steady_samples",double(steady.count));metric("steady_pairs",double(steady.pairs));
        metric("rx_rms_dbfs",db(steady.power,steady.count*32768.0*32768.0));
        metric("steady_sinad_db",sinad(steady));metric("steady_irr_db",irr(steady));
        metric("steady_reference",reverse?-tone:tone);
        metric("steady_cycles_per_sample",std::abs(steady.adjacent)>0?std::arg(steady.adjacent)/(2*PI):NAN);
        metric("steady_phase_step_max_rad",steady.pairs&&!steady.zero?steady.max_phase():NAN);
    }
    std::puts("}");
    u47_close(s);return (clean||allow_faults)?0:1;
}
