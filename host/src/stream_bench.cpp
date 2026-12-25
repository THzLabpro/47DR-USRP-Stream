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
    if(query&&query(8,cur.data(),ULONG(cur.size()*sizeof(CpuRecord)),nullptr)>=0) {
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
static void wait_for_work(uint32_t& spins) {
    if(spins<128) {++spins;_mm_pause();}
    else {spins=0;SwitchToThread();}
}
int main(int argc,char **argv) {
    std::string mode="counter",ip="127.0.0.1";uint16_t port=9102;
    double seconds=10,rate=0,tone=0.03125;uint64_t limit=0,buffer_bytes=128*1024*1024;uint32_t queues=4096;
    bool allow_faults=false,continuous=false,wide=false;
    double tx_gbps=-1;
    for(int i=1;i<argc;++i) {
        std::string a=argv[i];
        if(a=="--wide"){wide=true;continue;}
        if(a=="--allow-faults"){allow_faults=true;continue;}
        if(a=="--continuous"){continuous=true;continue;}
        if(i+1>=argc){std::fprintf(stderr,"Missing option value\n");return 2;}
        const char *v=argv[++i];
        if(a=="--mode")mode=v;else if(a=="--ip")ip=v;
        else if(a=="--port")port=uint16_t(std::stoul(v));
        else if(a=="--seconds")seconds=std::stod(v);
        else if(a=="--tx-gbps")tx_gbps=std::stod(v);
        else if(a=="--rate")rate=std::stod(v);
        else if(a=="--samples")limit=std::stoull(v);
        else if(a=="--queues")queues=uint32_t(std::stoul(v));
        else if(a=="--buffer-bytes")buffer_bytes=std::stoull(v);
        else if(a=="--tone")tone=std::stod(v);else return 2;
    }
    if((mode!="counter"&&mode!="prbs"&&mode!="tone")||seconds<=0||rate<0||std::abs(tone)>=0.5||limit%2040||
       (continuous&&limit))return 2;
    std::complex<double> tone_table[32];int16_t tone_sc16[64];
    const bool periodic_tone=std::remainder(tone*32.0,1.0)==0.0;
    for(unsigned j=0;j<32;++j) {
        double phase=2*PI*std::remainder(double(j)*tone,1.0);
        tone_table[j]=std::polar(1.0,phase);
        tone_sc16[2*j]=int16_t(std::lrint(6000*std::cos(phase))*4);
        tone_sc16[2*j+1]=int16_t(std::lrint(6000*std::sin(phase))*4);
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
    c.target_buffer_bytes=buffer_bytes;u47_session *s=nullptr;
    if(u47_open_paced(&c,&s,wide,tx_gbps)){std::fprintf(stderr,"open failed\n");return 2;}
    std::atomic<bool> producing{true};std::atomic<uint64_t> committed{0};auto begin=Clock::now();
    std::thread producer([&] {
        uint64_t seq=0;auto oscillator=std::complex<double>(1.0,0.0);
        const auto generator_step=std::polar(1.0,2*PI*tone);
        while(producing) {
            if(limit&&seq+2040>limit)break;
            if(rate>0) {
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
                        p[j*2]=int16_t(std::lrint(6000*oscillator.real())*4);
                        p[j*2+1]=int16_t(std::lrint(6000*oscillator.imag())*4);
                        oscillator*=generator_step;
                    }
                    double magnitude=std::abs(oscillator);if(magnitude>0)oscillator/=magnitude;
                }
            } else {
                auto *p=static_cast<uint8_t*>(b.data);
                for(uint32_t j=0;j<2040;j+=2)u47::put(p+j*4,word(mode,seq+j),8);
            }
            b.nsamples=2040;if(u47_commit_tx_block(s,&b))break;
            seq+=2040;committed.store(seq,std::memory_order_release);
        }
    });
    uint64_t compared=0,errors=0,received_end=0;
    double power=0,phase_error_max=0,phase_error_ratio=0;std::complex<double> corr{},image{},adjacent{},previous{};
    bool have_previous=false,draining=false,drain_timeout=false,measurement_started=false;
    uint32_t observed_status=0;u47_stats final_stats{};
    auto measurement_start=Clock::now(),measurement_end=measurement_start,drain_begin=measurement_start;
    auto last_rx_activity=begin,last_credit_activity=begin;
    auto max_stall=std::chrono::duration<double>::zero();
    uint64_t last_consumed=0;auto next_report=begin+std::chrono::seconds(1);
    while(true) {
        auto now=Clock::now();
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
            now=Clock::now();if(!measurement_started&&continuous){measurement_started=true;measurement_start=now;last_rx_activity=now;last_credit_activity=now;}
            observed_status|=b.status&7u;
            if(mode=="tone") {
                auto *p=static_cast<int16_t*>(b.data);
                auto oscillator=periodic_tone?tone_table[b.sample_seq&31u]:std::polar(1.0,2*PI*std::remainder(double(b.sample_seq)*tone,1.0));
                const auto *expected=reference+2*(b.sample_seq&31u);
                const bool exact=periodic_tone&&!std::memcmp(p,expected,b.nsamples*4);
                for(uint32_t j=0;j<b.nsamples;++j) {
                    // The first sample handles the cross-block transition (including gaps).
                    if(exact&&j==1&&b.nsamples>32) {
                        unsigned periods=(b.nsamples-1)/32;
                        corr+=double(periods)*period_corr;image+=double(periods)*period_image;
                        power+=periods*period_power;adjacent+=double(periods)*period_adjacent;
                        phase_error_max=std::max(phase_error_max,period_phase);
                        j+=periods*32;received_end+=periods*32;
                    }
                    if(periodic_tone)oscillator=tone_table[(b.sample_seq+j)&31u];
                    std::complex<double> z(p[2*j],p[2*j+1]);
                    corr+=z*std::conj(oscillator);image+=z*oscillator;power+=std::norm(z);
                    if(have_previous&&b.sample_seq+j==received_end) {
                        auto v=z*std::conj(previous);adjacent+=v;auto error=v*step_reference;
                        if(error.real()>0)phase_error_ratio=std::max(phase_error_ratio,std::abs(error.imag()/error.real()));
                        else phase_error_max=std::max(phase_error_max,std::abs(std::arg(error)));
                    }
                    previous=z;have_previous=true;received_end=b.sample_seq+j+1;
                    if(!periodic_tone)oscillator*=std::conj(step_reference);
                }
            } else {
                auto *p=static_cast<uint8_t*>(b.data);
                if((b.sample_seq&1)||(b.nsamples&1))++errors;
                for(uint32_t j=0;j+1<b.nsamples;j+=2)if(u47::get(p+j*4,8)!=word(mode,b.sample_seq+j))++errors;
            }
            compared+=b.nsamples;u47_release_rx_block(s);last_rx_activity=now;
        }
        u47_get_stats(s,&final_stats);now=Clock::now();
        if(final_stats.consumed_samples>last_consumed) {last_consumed=final_stats.consumed_samples;last_credit_activity=now;}
        if(measurement_started) {
            auto rx_idle=std::chrono::duration<double>(now-last_rx_activity);
            auto credit_idle=std::chrono::duration<double>(now-last_credit_activity);
            if(rx_idle>max_stall)max_stall=rx_idle;
            if(credit_idle>max_stall)max_stall=credit_idle;
        }
        if(now>=next_report) {
            std::printf("TELEMETRY seconds=%.3f compared=%llu consumed=%llu tx_queue=%llu rx_queue=%llu",
                std::chrono::duration<double>(now-begin).count(),(unsigned long long)compared,
                (unsigned long long)final_stats.consumed_samples,(unsigned long long)final_stats.tx_queue_blocks,
                (unsigned long long)final_stats.rx_queue_blocks);
            print_cpu();std::printf("\n");std::fflush(stdout);next_report+=std::chrono::seconds(1);
        }
        if(r==U47_AGAIN)SwitchToThread();
    }
    producing=false;if(producer.joinable())producer.join();
    if(!continuous){u47_get_stats(s,&final_stats);measurement_end=Clock::now();}
    if(measurement_started) {
        auto rx_idle=std::chrono::duration<double>(measurement_end-last_rx_activity);
        auto credit_idle=std::chrono::duration<double>(measurement_end-last_credit_activity);
        if(rx_idle>max_stall)max_stall=rx_idle;
        if(credit_idle>max_stall)max_stall=credit_idle;
    }
    const double measured_seconds=continuous&&measurement_started?std::chrono::duration<double>(measurement_end-measurement_start).count():
        std::chrono::duration<double>(measurement_end-begin).count();
    const double achieved_sps=measured_seconds>0?double(compared)/measured_seconds:0;
    const uint64_t outstanding=final_stats.tx_samples>=final_stats.consumed_samples?final_stats.tx_samples-final_stats.consumed_samples:UINT64_MAX;
    const uint64_t outstanding_limit=buffer_bytes/4+2040;
    const bool rate_ok=rate<=0||achieved_sps>=rate*0.90;
    const bool clean=!drain_timeout&&(continuous||compared==committed.load())&&compared>0&&errors==0&&
        observed_status==0&&final_stats.host_queue_drops==0&&final_stats.rx_sequence_gaps==0&&
        final_stats.malformed_packets==0&&final_stats.underflow_cnt==0&&final_stats.overflow_cnt==0&&
        final_stats.seq_err_cnt==0&&!(final_stats.status&(U47_STATUS_STALLED|U47_STATUS_CREDIT_TIMEOUT))&&
        (!continuous||max_stall<std::chrono::milliseconds(500))&&rate_ok&&outstanding<=outstanding_limit&&(!limit||compared==limit);
    double signal=compared?std::norm(corr)/double(compared):0;
    phase_error_max=std::max(phase_error_max,std::atan(phase_error_ratio));
    double residual=std::max(1e-20,power-signal);
    if(mode=="tone")std::printf("TONE sinad_db=%.6f image_rejection_db=%.6f measured_cycles_per_sample=%.12f max_phase_step_error_rad=%.9f\n",
        10*std::log10(signal/residual),10*std::log10(std::norm(corr)/std::max(1e-20,std::norm(image))),
        std::arg(adjacent)/(2*PI),phase_error_max);
    std::printf("RESULT {\"pass\":%s,\"mode\":\"%s\",\"measurement\":\"%s\",\"samples_compared\":%llu,\"mismatch_words\":%llu,\"tx_samples\":%llu,\"rx_samples\":%llu,\"consumed_samples\":%llu,\"outstanding_samples\":%llu,\"host_queue_drops\":%llu,\"rx_sequence_gaps\":%llu,\"malformed\":%llu,\"underflow\":%u,\"overflow\":%u,\"seq_err\":%u,\"observed_status\":%u,\"status\":%u,\"measured_seconds\":%.6f,\"achieved_sps\":%.3f,\"max_stall_ms\":%.3f,\"evidence\":\"%s\"}\n",
        clean?"true":"false",mode.c_str(),continuous?"continuous_window":"finite_drain",(unsigned long long)compared,(unsigned long long)errors,
        (unsigned long long)final_stats.tx_samples,(unsigned long long)final_stats.rx_samples,(unsigned long long)final_stats.consumed_samples,
        (unsigned long long)outstanding,(unsigned long long)final_stats.host_queue_drops,(unsigned long long)final_stats.rx_sequence_gaps,
        (unsigned long long)final_stats.malformed_packets,final_stats.underflow_cnt,final_stats.overflow_cnt,final_stats.seq_err_cnt,
        observed_status,final_stats.status,measured_seconds,achieved_sps,max_stall.count()*1000.0,
        ip=="127.0.0.1"?"localhost_protocol_simulator":"remote_udp_peer_unverified");
    u47_close(s);return (clean||allow_faults)?0:1;
}
