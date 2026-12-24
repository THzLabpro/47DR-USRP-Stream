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
#include <string>
#include <thread>
#include <vector>
using Clock=std::chrono::steady_clock;
constexpr double PI=3.14159265358979323846;
struct CpuRecord {LARGE_INTEGER idle,kernel,user,dpc,interrupt;ULONG count;};
static void print_cpu() {
    using Query=LONG(WINAPI*)(ULONG,PVOID,ULONG,PULONG);
    static Query query=[] {
        Query result=nullptr;
        auto address=GetProcAddress(GetModuleHandleA("ntdll.dll"),"NtQuerySystemInformation");
        static_assert(sizeof(result)==sizeof(address),"Windows function pointer size");
        std::memcpy(&result,&address,sizeof(result));return result;
    }();
    SYSTEM_INFO info{};GetSystemInfo(&info);std::vector<CpuRecord> cur(info.dwNumberOfProcessors);
    static std::vector<CpuRecord> prev;
    std::printf(" cpu_percent=[");
    if(query && query(8,cur.data(),ULONG(cur.size()*sizeof(CpuRecord)),nullptr)>=0) {
        for(size_t i=0;i<cur.size();++i) {
            double busy=0;
            if(prev.size()==cur.size()) {
                auto total=cur[i].kernel.QuadPart-prev[i].kernel.QuadPart+cur[i].user.QuadPart-prev[i].user.QuadPart;
                auto idle=cur[i].idle.QuadPart-prev[i].idle.QuadPart;
                if(total>0)busy=100.0*(1-double(idle)/double(total));
            }
            std::printf("%s%.1f",i?",":"",busy);
        }
        prev=std::move(cur);
    }
    std::printf("]");
}
static uint64_t word(const std::string& mode,uint64_t sample) {
    return mode=="prbs"?u47::prbs_word(sample/2):sample/2;
}
int main(int argc,char **argv) {
    std::string mode="counter",ip="127.0.0.1";uint16_t port=19102;
    double seconds=10,rate=0,tone=0.03125;uint64_t limit=0,buffer_bytes=128*1024*1024;uint32_t queues=256;
    bool allow_faults=false,continuous=false;
    for(int i=1;i<argc;++i) {
        std::string a=argv[i];
        if(a=="--allow-faults"){allow_faults=true;continue;}
        if(a=="--continuous"){continuous=true;continue;}
        if(i+1>=argc){std::fprintf(stderr,"Missing option value\n");return 2;}
        const char *v=argv[++i];
        if(a=="--mode")mode=v;else if(a=="--ip")ip=v;
        else if(a=="--port")port=uint16_t(std::stoul(v));
        else if(a=="--seconds")seconds=std::stod(v);
        else if(a=="--rate")rate=std::stod(v);
        else if(a=="--samples")limit=std::stoull(v);
        else if(a=="--queues")queues=uint32_t(std::stoul(v));
        else if(a=="--buffer-bytes")buffer_bytes=std::stoull(v);
        else if(a=="--tone")tone=std::stod(v);else return 2;
    }
    if((mode!="counter"&&mode!="prbs"&&mode!="tone")||seconds<=0||std::abs(tone)>=0.5||limit%2040||
       (continuous&&limit))return 2;
    // A rational default tone repeats every 32 samples. Reuse its exact
    // reference values so measurement work does not dominate the receive loop.
    std::complex<double> tone_table[32];int16_t tone_sc16[64];
    const bool periodic_tone=std::remainder(tone*32.0,1.0)==0.0;
    for(unsigned j=0;j<32;++j) {
        double phase=2*PI*std::remainder(double(j)*tone,1.0);
        tone_table[j]=std::polar(1.0,phase);
        tone_sc16[2*j]=int16_t(std::lrint(6000*std::cos(phase))*4);
        tone_sc16[2*j+1]=int16_t(std::lrint(6000*std::sin(phase))*4);
    }
    const auto step_reference=std::polar(1.0,-2*PI*tone);
    u47_config c{};u47_default_config(&c);c.peer_ip=ip.c_str();c.peer_port=port;c.queue_blocks=queues;
    c.target_buffer_bytes=buffer_bytes;u47_session *s=nullptr;
    if(u47_open(&c,&s)){std::fprintf(stderr,"open failed\n");return 2;}
    std::atomic<bool> producing{true};std::atomic<uint64_t> committed{0};auto begin=Clock::now();
    std::thread producer([&] {
        uint64_t seq=0;
        while(producing) {
            if(limit && seq+2040>limit)break;
            if(rate>0 && double(seq)/rate>std::chrono::duration<double>(Clock::now()-begin).count()) {
                std::this_thread::sleep_for(std::chrono::milliseconds(1));continue;
            }
            u47_block b{};int r=u47_acquire_tx_block(s,&b);
            if(r==U47_AGAIN){std::this_thread::sleep_for(std::chrono::microseconds(100));continue;}
            if(r)break;
            if(mode=="tone") {
                auto *p=static_cast<int16_t*>(b.data);
                for(uint32_t j=0;j<2040;++j) {
                    if(periodic_tone) {
                        unsigned k=unsigned(seq+j)&31u;
                        p[j*2]=tone_sc16[k*2];p[j*2+1]=tone_sc16[k*2+1];continue;
                    }
                    double phase=2*PI*std::remainder(double(seq+j)*tone,1.0);
                    p[j*2]=int16_t(std::lrint(6000*std::cos(phase))*4);
                    p[j*2+1]=int16_t(std::lrint(6000*std::sin(phase))*4);
                }
            }else {
                auto *p=static_cast<uint8_t*>(b.data);
                for(uint32_t j=0;j<2040;j+=2)u47::put(p+j*4,word(mode,seq+j),8);
            }
            b.nsamples=2040;if(u47_commit_tx_block(s,&b))break;
            seq+=2040;committed=seq;
        }
    });
    uint64_t compared=0,errors=0,last_total=0,received_end=0;
    double power=0,phase_error_max=0,phase_error_ratio=0;std::complex<double> corr{},image{},mean{},adjacent{},previous{};
    bool have_previous=false,draining=false,drain_timeout=false;
    uint32_t observed_status=0;u47_stats window_stats{};
    auto measurement_end=begin;
    auto next=begin+std::chrono::seconds(1),drain_begin=begin;
    while(true) {
        if(!draining && (std::chrono::duration<double>(Clock::now()-begin).count()>=seconds ||
                         (limit && compared>=limit))) {
            // Snapshot while production is still active. A real converter keeps
            // running after the host stops, so its shutdown starvation belongs
            // outside this explicitly selected continuous measurement window.
            if(continuous) {
                u47_get_stats(s,&window_stats);measurement_end=Clock::now();break;
            }
            producing=false;producer.join();draining=true;drain_begin=Clock::now();
        }
        if(draining && compared>=committed.load()) {
            u47_stats final_credit{};u47_get_stats(s,&final_credit);
            if(final_credit.consumed_samples>=committed.load())break;
        }
        if(draining && Clock::now()-drain_begin>std::chrono::seconds(5)) {
            drain_timeout=true;break;
        }
        u47_block b{};int r=u47_acquire_rx_block(s,&b);
        if(!r) {
            observed_status|=b.status&7u;
            if(mode=="tone") {
                auto *p=static_cast<int16_t*>(b.data);
                for(uint32_t j=0;j<b.nsamples;++j) {
                    std::complex<double> z(p[2*j],p[2*j+1]);
                    auto oscillator=periodic_tone?tone_table[(b.sample_seq+j)&31u]:
                        std::polar(1.0,2*PI*std::remainder(double(b.sample_seq+j)*tone,1.0));
                    corr+=z*std::conj(oscillator);image+=z*oscillator;mean+=z;power+=std::norm(z);
                    if(have_previous && b.sample_seq+j==received_end) {
                        auto v=z*std::conj(previous);adjacent+=v;
                        auto error=v*step_reference;
                        if(error.real()>0)phase_error_ratio=std::max(phase_error_ratio,std::abs(error.imag()/error.real()));
                        else phase_error_max=std::max(phase_error_max,std::abs(std::arg(error)));
                    }
                    previous=z;have_previous=true;received_end=b.sample_seq+j+1;
                }
            }else {
                auto *p=static_cast<uint8_t*>(b.data);
                if((b.sample_seq&1)||(b.nsamples&1))++errors;
                for(uint32_t j=0;j+1<b.nsamples;j+=2)if(u47::get(p+j*4,8)!=word(mode,b.sample_seq+j))++errors;
            }
            compared+=b.nsamples;u47_release_rx_block(s);
        }else std::this_thread::sleep_for(std::chrono::microseconds(100));
        if(Clock::now()>=next) {
            u47_stats st{};u47_get_stats(s,&st);
            std::printf("TELEMETRY seconds=%.3f samples_per_second=%llu ddr_level=%llu tx_queue=%llu rx_queue=%llu underflow=%u overflow=%u seq_err=%u",
                std::chrono::duration<double>(Clock::now()-begin).count(),(unsigned long long)(compared-last_total),
                (unsigned long long)st.ddr_level_bytes,(unsigned long long)st.tx_queue_blocks,
                (unsigned long long)st.rx_queue_blocks,st.underflow_cnt,st.overflow_cnt,st.seq_err_cnt);
            print_cpu();MEMORYSTATUSEX mem{};mem.dwLength=sizeof(mem);GlobalMemoryStatusEx(&mem);
            std::printf(" available_memory=%llu\n",(unsigned long long)mem.ullAvailPhys);std::fflush(stdout);
            last_total=compared;next+=std::chrono::seconds(1);
        }
    }
    producing=false;if(producer.joinable())producer.join();u47_stats st{};
    if(continuous)st=window_stats;else {u47_get_stats(s,&st);measurement_end=Clock::now();}
    bool clean=!drain_timeout && (continuous||compared==committed.load()) && compared>0 && errors==0 &&
        observed_status==0 && st.host_queue_drops==0 && st.rx_sequence_gaps==0 &&
        st.malformed_packets==0 && st.underflow_cnt==0 && st.overflow_cnt==0 && st.seq_err_cnt==0 &&
        (!limit||compared==limit);
    double signal=compared?std::norm(corr)/double(compared):0;
    phase_error_max=std::max(phase_error_max,std::atan(phase_error_ratio));
    double residual=std::max(1e-20,power-signal);
    if(mode=="tone")std::printf("TONE sinad_db=%.6f image_rejection_db=%.6f measured_cycles_per_sample=%.12f max_phase_step_error_rad=%.9f\n",
        10*std::log10(signal/residual),10*std::log10(std::norm(corr)/std::max(1e-20,std::norm(image))),
        std::arg(adjacent)/(2*PI),phase_error_max);
    std::printf("RESULT {\"pass\":%s,\"mode\":\"%s\",\"measurement\":\"%s\",\"samples_compared\":%llu,\"mismatch_words\":%llu,\"tx_samples\":%llu,\"rx_samples\":%llu,\"host_queue_drops\":%llu,\"rx_sequence_gaps\":%llu,\"malformed\":%llu,\"underflow\":%u,\"overflow\":%u,\"seq_err\":%u,\"observed_status\":%u,\"seconds\":%.6f,\"evidence\":\"%s\"}\n",
        clean?"true":"false",mode.c_str(),continuous?"continuous_window":"finite_drain",(unsigned long long)compared,(unsigned long long)errors,
        (unsigned long long)st.tx_samples,(unsigned long long)st.rx_samples,(unsigned long long)st.host_queue_drops,
        (unsigned long long)st.rx_sequence_gaps,(unsigned long long)st.malformed_packets,
        st.underflow_cnt,st.overflow_cnt,st.seq_err_cnt,observed_status,std::chrono::duration<double>(measurement_end-begin).count(),
        ip=="127.0.0.1"?"localhost_protocol_simulator":"remote_udp_peer_unverified");
    u47_close(s);return (clean||allow_faults)?0:1;
}
