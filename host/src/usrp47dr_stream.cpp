#define U47_BUILD
#include "usrp47dr_stream.h"
#include "stream_protocol.hpp"
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <mmsystem.h>
#include <malloc.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <immintrin.h>
#include <condition_variable>
#include <cstring>
#include <memory>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <new>
#include <thread>
#include <vector>

namespace {
constexpr size_t STRIDE=(64+u47::PAYLOAD+63)&~size_t(63);
constexpr uint32_t BOARD_STATUS_MASK=7u;
constexpr auto CREDIT_TIMEOUT=std::chrono::milliseconds(1500);
// Ethernet header + IPv4 + UDP + FCS + preamble + IFG, without VLAN.
constexpr double WIRE_OVERHEAD=66;
constexpr double MAX_FRAME=u47::HEADER+u47::PAYLOAD+WIRE_OVERHEAD;
std::mutex timer_mutex;
unsigned timer_users=0;

bool acquire_timer_resolution() {
    std::lock_guard<std::mutex> lock(timer_mutex);
    if(timer_users==0 && timeBeginPeriod(1)!=TIMERR_NOERROR)return false;
    ++timer_users;
    return true;
}

void release_timer_resolution() {
    std::lock_guard<std::mutex> lock(timer_mutex);
    if(timer_users && --timer_users==0)timeEndPeriod(1);
}

void *default_alloc(size_t n,size_t a,void*) {return _aligned_malloc(n,a);}
void default_free(void *p,void*) {_aligned_free(p);}
struct Metadata {uint64_t seq=0;uint32_t n=0,status=0,slot=0;};
struct Queue {
    alignas(64) std::atomic<uint64_t> head{0};
    alignas(64) std::atomic<uint64_t> tail{0};
    uint8_t *memory=nullptr;uint32_t count=0;
    std::vector<Metadata> meta;
    uint8_t *packet(uint64_t i) {return memory+(i%count)*STRIDE+32;}
    uint8_t *data(uint64_t i) {return packet(i)+32;}
    uint64_t size()const{
        uint64_t t=tail.load(std::memory_order_acquire);
        return head.load(std::memory_order_acquire)-t;
    }
};
// Vitis MinGW 10 lacks mswsock.h's Windows 8 Registered I/O declarations.
// Layout follows the Windows SDK RIO_EXTENSION_FUNCTION_TABLE (x64).
struct RioBuf {void *id;ULONG offset,length;};
struct RioResult {LONG status;ULONG bytes;ULONGLONG socket,request;};
struct RioNotification {
    DWORD type=1; HANDLE event=nullptr;BOOL reset=TRUE;void *padding=nullptr;
};
struct RioApi {
    DWORD size;
    using Submit=BOOL(WINAPI*)(void*,RioBuf*,ULONG,DWORD,void*);
    Submit receive;FARPROC receiveEx;Submit send;FARPROC sendEx;
    void (WINAPI *closeCQ)(void*);
    void *(WINAPI *createCQ)(DWORD,RioNotification*);
    void *(WINAPI *createRQ)(SOCKET,ULONG,ULONG,ULONG,ULONG,void*,void*,void*);
    ULONG (WINAPI *dequeue)(void*,RioResult*,ULONG);
    void (WINAPI *deregister)(void*);
    int (WINAPI *notify)(void*);
    void *(WINAPI *reg)(char*,DWORD);
    FARPROC resizeCQ,resizeRQ;
};
static_assert(sizeof(RioApi)==112&&sizeof(RioResult)==24&&sizeof(RioBuf)==16,"Winsock RIO ABI");
constexpr DWORD RIO_MSG_DEFER=2,RIO_MSG_COMMIT_ONLY=8;
constexpr ULONG RIO_CORRUPT_CQ=0xffffffff;
struct Rio {
    RioApi api{};
    void *rq=nullptr,*rcq=nullptr,*scq=nullptr,*rxid=nullptr;
    std::vector<RioBuf> txbuf;
    std::vector<uint8_t> done;
    uint32_t depth=0;
    uint64_t posted=0;
    uint32_t pending=0;
    bool control_pending=false;
    uint8_t control[32]{};
    RioBuf cmd{};
    static bool valid(void *id) {return id&&uintptr_t(id)!=0xffffffffu;}
    void close() {
        if(rcq)api.closeCQ(rcq);
        if(scq)api.closeCQ(scq);
        if(valid(rxid))api.deregister(rxid);
        for(auto &b:txbuf)if(valid(b.id))api.deregister(b.id);
        if(valid(cmd.id))api.deregister(cmd.id);
        rq=rcq=scq=rxid=cmd.id=nullptr;
        txbuf.clear();
    }
    bool post_rx(uint32_t slot) {
        RioBuf b{rxid,ULONG(slot*STRIDE+32),8192};
        return api.receive(rq,&b,1,RIO_MSG_DEFER,reinterpret_cast<void*>(uintptr_t(slot)));
    }
    bool commit_rx() {return api.receive(rq,nullptr,0,RIO_MSG_COMMIT_ONLY,nullptr);}
    bool open(SOCKET sock,HANDLE event,Queue &tx,Queue &rx) {
        GUID id={0x8509e081,0x96dd,0x4005,{0xb1,0x65,0x9e,0x2e,0xe8,0xc7,0x9e,0x3f}};
        DWORD bytes=0;
        if(WSAIoctl(sock,_WSAIORW(IOC_WS2,36),&id,sizeof(id),&api,sizeof(api),&bytes,nullptr,nullptr)
           ||bytes<sizeof(api)||api.size<sizeof(api))return false;
        depth=std::min(rx.count,4096u);
        RioNotification notification;notification.event=event;
        rcq=api.createCQ(depth,&notification);scq=api.createCQ(depth+1,nullptr);
        if(!rcq||!scq)return false;
        rq=api.createRQ(sock,depth,1,depth+1,1,rcq,scq,nullptr);
        if(!rq)return false;
        rxid=api.reg(reinterpret_cast<char*>(rx.memory),DWORD((rx.count+depth)*STRIDE));
        if(!valid(rxid))return false;
        // Winsock gives exclusive use of an entire TX registration to
        // each pending send. Each ring slot therefore has its own ID.
        txbuf.resize(tx.count);done.resize(tx.count);
        for(uint32_t i=0;i<tx.count;++i) {
            txbuf[i].id=api.reg(reinterpret_cast<char*>(tx.packet(i)),8192);
            if(!valid(txbuf[i].id))return false;
        }
        cmd={api.reg(reinterpret_cast<char*>(control),32),0,32};
        if(!valid(cmd.id))return false;
        for(uint32_t i=0;i<depth;++i)if(!post_rx(i))return false;
        if(!commit_rx())return false;
        for(uint32_t i=0;i<rx.count;++i)rx.meta[i].slot=depth+i;
        return true;
    }
    bool command(uint8_t type) {
        u47::Header h;h.type=type;u47::encode(control,h);
        control_pending=api.send(rq,&cmd,1,0,nullptr);
        return control_pending;
    }
    // Out-of-order completions must never release an earlier pending lease.
    int reap(Queue &tx) {
        RioResult batch[64];
        ULONG n=api.dequeue(scq,batch,64);
        if(n==RIO_CORRUPT_CQ)return WSAEINVAL;
        for(ULONG i=0;i<n;++i) {
            auto &r=batch[i];
            if(!r.request) {
                control_pending=false;
                if(r.status)return r.status;
                continue;
            }
            uint32_t slot=uint32_t(r.request-1);
            if(slot>=tx.count||r.status||r.bytes!=txbuf[slot].length)return r.status?r.status:WSAEINVAL;
            done[slot]=1;--pending;
        }
        if(n) {
            uint64_t t=tx.tail.load(std::memory_order_relaxed);
            while(t<posted&&done[t%tx.count]) {done[t%tx.count]=0;++t;}
            tx.tail.store(t,std::memory_order_release);
        }
        return 0;
    }
};
void tune_thread(int32_t cpu) {
    auto thread=GetCurrentThread();
    bool priority=SetThreadPriority(thread,THREAD_PRIORITY_TIME_CRITICAL);
    bool bound=cpu<0||(cpu<int32_t(sizeof(DWORD_PTR)*8)&&SetThreadAffinityMask(thread,DWORD_PTR(1)<<cpu));
    if(std::getenv("U47_IO_TRACE"))
        std::fprintf(stderr,"WORKER cpu=%d affinity_ok=%d priority_ok=%d\n",cpu,int(bound),int(priority));
}
int64_t monotonic_ticks() {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}
}

struct u47_session {
    SOCKET sock=INVALID_SOCKET;u47_config cfg{};Queue tx,rx;Rio rio;
    WSAEVENT socket_event=WSA_INVALID_EVENT,stop_event=WSA_INVALID_EVENT;
    std::atomic<bool> running{false},credit_ready{false};
    std::thread tx_thread,rx_thread;
    std::mutex tx_mutex;std::condition_variable tx_cv;
    bool tx_lease=false,rx_lease=false,owns_wsa=false,timer_lease=false;
    std::atomic<uint64_t> tx_packets{0},rx_packets{0},tx_samples{0},rx_samples{0};
    std::atomic<uint64_t> host_drops{0},rx_gaps{0},bad{0},consumed{0},free_bytes{0},level{0},capacity{0};
    std::atomic<uint32_t> underflow{0},overflow{0},seq_err{0},status{0};
    std::atomic<int32_t> error{0};
    std::atomic<int64_t> last_credit_tick{0};
    double bytes_per_second=0,burst_bytes=0;
    int send_buffer=0,recv_buffer=0;
    uint64_t next_tx_seq=0;
    ~u47_session() {
        running=false;
        if(stop_event!=WSA_INVALID_EVENT)WSASetEvent(stop_event);
        tx_cv.notify_all();
        if(tx_thread.joinable())tx_thread.join();
        if(rx_thread.joinable())rx_thread.join();
        if(sock!=INVALID_SOCKET) {
            if(rio.rq) {
                auto drain=[&] {
                    auto deadline=std::chrono::steady_clock::now()+std::chrono::milliseconds(100);
                    while(rio.pending||rio.control_pending) {
                        if(rio.reap(tx)||std::chrono::steady_clock::now()>deadline)return false;
                        _mm_pause();
                    }
                    return true;
                };
                if(drain()&&rio.command(u47::STOP))drain();
            } else {
                uint8_t stop[32];u47::Header h;h.type=u47::STOP;u47::encode(stop,h);
                send(sock,reinterpret_cast<char*>(stop),32,0);
            }
            closesocket(sock);
            rio.close();
        }
        if(socket_event!=WSA_INVALID_EVENT)WSACloseEvent(socket_event);
        if(stop_event!=WSA_INVALID_EVENT)WSACloseEvent(stop_event);
        if(tx.memory)cfg.custom_free(tx.memory,cfg.allocator_context);
        if(rx.memory)cfg.custom_free(rx.memory,cfg.allocator_context);
        if(timer_lease)release_timer_resolution();
        if(owns_wsa)WSACleanup();
    }
};

static void io_failed(u47_session *s,int e) {
    s->error=e;
    s->status.fetch_or(U47_STATUS_STALLED);
    s->running=false;
    WSASetEvent(s->stop_event);s->tx_cv.notify_all();
}

static void transmit_rio(u47_session *s) {
    using Clock=std::chrono::steady_clock;
    auto &rio=s->rio;
    auto &q=s->tx;
    auto tick=Clock::now(),hello=tick-std::chrono::seconds(1),active=tick;
    auto blocked=Clock::time_point{};
    double tokens=s->burst_bytes;
    uint64_t sent=0;
    while(s->running) {
        if(rio.pending||rio.control_pending) {
            if(int error=rio.reap(q)) {io_failed(s,error);return;}
        }
        auto now=Clock::now();
        if(!s->credit_ready.load(std::memory_order_acquire)) {
            if(!rio.control_pending&&now-hello>=std::chrono::milliseconds(100)) {
                if(!rio.command(u47::HELLO)) {io_failed(s,WSAGetLastError());return;}
                hello=now;
            }
            std::unique_lock<std::mutex> lock(s->tx_mutex);
            s->tx_cv.wait_for(lock,std::chrono::milliseconds(5),[&]{return !s->running||s->credit_ready.load();});
            continue;
        }
        auto last=Clock::time_point(std::chrono::nanoseconds(s->last_credit_tick.load()));
        if(sent&&now-last>CREDIT_TIMEOUT)s->status.fetch_or(U47_STATUS_CREDIT_TIMEOUT);
        uint64_t head=q.head.load(std::memory_order_acquire);
        if(head==rio.posted||rio.pending==rio.depth) {
            if(rio.pending||now-active<std::chrono::microseconds(40)) {_mm_pause();continue;}
            std::unique_lock<std::mutex> lock(s->tx_mutex);
            s->tx_cv.wait_for(lock,std::chrono::milliseconds(1),[&]{return !s->running||q.head.load()!=rio.posted;});
            continue;
        }
        uint64_t consumed=s->consumed.load(std::memory_order_acquire);
        uint64_t limit=std::min(s->capacity.load(),s->cfg.target_buffer_bytes);
        uint64_t used=(sent>=consumed?sent-consumed:0)*4;
        if(used+q.meta[rio.posted%q.count].n*4>limit) {
            if(blocked==Clock::time_point{})blocked=now;
            if(now-blocked>CREDIT_TIMEOUT)s->status.fetch_or(U47_STATUS_STALLED);
            std::unique_lock<std::mutex> lock(s->tx_mutex);
            s->tx_cv.wait_for(lock,std::chrono::milliseconds(2),[&]{return !s->running||s->consumed.load()>consumed;});
            continue;
        }
        blocked={};
        if(s->bytes_per_second>0) {
            tokens=std::min(s->burst_bytes,tokens+std::chrono::duration<double>(now-tick).count()*s->bytes_per_second);
            tick=now;
        }
        // Wait for a small burst only under high-rate sustained load.
        // A lone packet and low rate applications never wait for peers.
        unsigned target=s->burst_bytes>4*MAX_FRAME?6:3;
        if(s->bytes_per_second>=1e9&&head-rio.posted>=target&&tokens<target*MAX_FRAME&&
           limit-used>=target*u47::PAYLOAD) {_mm_pause();continue;}
        unsigned count=0;
        while(rio.posted<head&&rio.pending<rio.depth&&count<32) {
            auto slot=rio.posted%q.count;
            auto &m=q.meta[slot];
            uint32_t bytes=4*m.n;
            double cost=bytes+u47::HEADER+WIRE_OVERHEAD;
            if(used+bytes>limit)break;
            if(s->bytes_per_second>0&&tokens<cost) {
                if(!count&&(cost-tokens)/s->bytes_per_second>=0.002) {
                    std::unique_lock<std::mutex> lock(s->tx_mutex);
                    s->tx_cv.wait_for(lock,std::chrono::duration<double>(std::min(0.1,(cost-tokens)/s->bytes_per_second-0.001)),
                                      [&]{return !s->running;});
                }
                break;
            }
            u47::Header h;h.nsamples=uint16_t(m.n);h.pkt_seq=rio.posted;h.sample_seq=m.seq;
            u47::encode(q.packet(slot),h);
            auto &b=rio.txbuf[slot];b.length=bytes+u47::HEADER;
            if(!rio.api.send(rio.rq,&b,1,RIO_MSG_DEFER,reinterpret_cast<void*>(slot+1))) {
                io_failed(s,WSAGetLastError());return;
            }
            if(s->bytes_per_second>0)tokens-=cost;
            ++count;++rio.pending;++rio.posted;sent+=m.n;used+=bytes;
        }
        if(!count) {_mm_pause();continue;}
        s->tx_samples.store(sent,std::memory_order_release);
        if(!rio.api.send(rio.rq,nullptr,0,RIO_MSG_COMMIT_ONLY,nullptr)) {io_failed(s,WSAGetLastError());return;}
        s->tx_packets.store(rio.posted,std::memory_order_relaxed);
        active=now;
    }
}
static void transmit(u47_session *s) {
    tune_thread(s->cfg.tx_cpu);
    if(s->rio.rq) {transmit_rio(s);return;}
    uint64_t packet_seq=0;
    auto hello_time=std::chrono::steady_clock::now()-std::chrono::seconds(1);
    auto token_time=std::chrono::steady_clock::now();double tokens=s->burst_bytes;
    auto blocked_since=std::chrono::steady_clock::time_point{};
    while(s->running) {
        auto now=std::chrono::steady_clock::now();
        if(!s->credit_ready.load(std::memory_order_acquire)) {
            if(now-hello_time>std::chrono::milliseconds(100)) {
                uint8_t p[32];u47::Header h;h.type=u47::HELLO;u47::encode(p,h);
                int n=send(s->sock,reinterpret_cast<char*>(p),32,0);
                if(n==SOCKET_ERROR && WSAGetLastError()!=WSAEWOULDBLOCK)s->error=WSAGetLastError();
                hello_time=now;
            }
            std::unique_lock<std::mutex> lock(s->tx_mutex);
            s->tx_cv.wait_until(lock,hello_time+std::chrono::milliseconds(100),[&]{return !s->running||s->credit_ready.load(std::memory_order_acquire);});
            continue;
        }

        auto last_credit=std::chrono::steady_clock::time_point(std::chrono::nanoseconds(s->last_credit_tick.load(std::memory_order_acquire)));
        if(s->tx_samples.load(std::memory_order_acquire)>0 && now-last_credit>CREDIT_TIMEOUT) {
            s->status.fetch_or(U47_STATUS_CREDIT_TIMEOUT,std::memory_order_acq_rel);
        }
        uint64_t t=s->tx.tail.load(std::memory_order_relaxed);
        if(t==s->tx.head.load(std::memory_order_acquire)) {
            blocked_since={};
            std::unique_lock<std::mutex> lock(s->tx_mutex);
            s->tx_cv.wait(lock,[&]{return !s->running||s->tx.tail.load(std::memory_order_relaxed)!=s->tx.head.load(std::memory_order_acquire);});
            continue;
        }
        auto m=s->tx.meta[t%s->tx.count];uint64_t sent=s->tx_samples.load(std::memory_order_acquire);
        uint64_t consumed=s->consumed.load(std::memory_order_acquire);
        uint64_t used_bytes=(sent>=consumed?sent-consumed:0)*4ull;
        uint64_t limit=std::min(s->capacity.load(std::memory_order_acquire),s->cfg.target_buffer_bytes);
        uint64_t packet_bytes=uint64_t(m.n)*4ull;
        if(limit<packet_bytes || used_bytes>limit-packet_bytes) {
            if(blocked_since==std::chrono::steady_clock::time_point{})blocked_since=now;
            if(now-blocked_since>CREDIT_TIMEOUT)s->status.fetch_or(U47_STATUS_STALLED,std::memory_order_acq_rel);
            std::unique_lock<std::mutex> lock(s->tx_mutex);
            s->tx_cv.wait_for(lock,std::chrono::milliseconds(10),[&]{return !s->running||s->consumed.load(std::memory_order_acquire)>consumed;});
            continue;
        }
        blocked_since={};

        const auto wire_bytes=packet_bytes+u47::HEADER+WIRE_OVERHEAD;
        if(s->bytes_per_second>0) {
            const auto elapsed=std::chrono::duration<double>(now-token_time).count();
            tokens=std::min(s->burst_bytes,tokens+elapsed*s->bytes_per_second);
            token_time=now;
            if(tokens<wire_bytes) {
                const double delay=(wire_bytes-tokens)/s->bytes_per_second;
                // Windows timed waits can round microseconds to a full scheduler tick.
                if(delay>=0.002) {
                    std::unique_lock<std::mutex> lock(s->tx_mutex);
                    s->tx_cv.wait_for(lock,std::chrono::duration<double>(std::min(0.1,delay-0.001)),
                                      [&]{return !s->running;});
                } else {
                    const auto deadline=now+std::chrono::duration<double>(delay);
                    while(s->running&&std::chrono::steady_clock::now()<deadline)_mm_pause();
                }
                continue;
            }
        }

        u47::Header h;h.nsamples=uint16_t(m.n);h.pkt_seq=packet_seq;h.sample_seq=m.seq;
        auto p=s->tx.packet(t);u47::encode(p,h);int bytes=int(u47::HEADER+size_t(m.n)*4);
        // Publish the in-flight samples before send. A peer can return CREDIT_STAT immediately.
        s->tx_samples.fetch_add(m.n,std::memory_order_acq_rel);
        int n=send(s->sock,reinterpret_cast<char*>(p),bytes,0);
        if(n!=bytes) {
            s->tx_samples.fetch_sub(m.n,std::memory_order_acq_rel);
            int e=WSAGetLastError();s->error=e;
            if(e!=WSAEWOULDBLOCK)s->status.fetch_or(U47_STATUS_STALLED,std::memory_order_acq_rel);
            std::unique_lock<std::mutex> lock(s->tx_mutex);
            s->tx_cv.wait_for(lock,std::chrono::milliseconds(10),[&]{return !s->running;});
            continue;
        }
        if(s->bytes_per_second>0)tokens-=wire_bytes;
        s->tx_packets.fetch_add(1,std::memory_order_relaxed);
        ++packet_seq;s->tx.tail.store(t+1,std::memory_order_release);
    }
}

static void receive(u47_session *s) {
    tune_thread(s->cfg.rx_cpu);std::array<uint8_t,32+u47::PAYLOAD> discard{};
    uint64_t expected_pkt=0,expected_sample=0;uint32_t snapshot=0;bool have_credit=false;
    WSAEVENT events[2]={s->stop_event,s->socket_event};
    auto accept=[&](uint8_t *p,size_t n,uint64_t h,bool full,uint32_t &slot) {
        u47::Credit c;
        if(u47::decode_credit(p,size_t(n),c)) {
            if(c.stream!=0||(have_credit&&int32_t(c.snapshot-snapshot)<=0))return;
            if(c.consumed>s->tx_samples.load(std::memory_order_acquire)) {++s->bad;return;}
            if(have_credit&&c.consumed<s->consumed.load(std::memory_order_acquire)) {++s->bad;return;}
            snapshot=c.snapshot;have_credit=true;s->capacity.store(c.free_bytes+c.level_bytes,std::memory_order_release);
            s->free_bytes.store(c.free_bytes,std::memory_order_release);s->level.store(c.level_bytes,std::memory_order_release);
            s->underflow.store(c.underflow,std::memory_order_release);s->overflow.store(c.overflow,std::memory_order_release);
            s->seq_err.store(c.seq_err,std::memory_order_release);
            uint32_t board=(c.underflow?1u:0u)|(c.overflow?2u:0u)|(c.seq_err?4u:0u);
            s->status.fetch_and(~BOARD_STATUS_MASK,std::memory_order_acq_rel);
            if(board)s->status.fetch_or(board,std::memory_order_acq_rel);
            s->consumed.store(c.consumed,std::memory_order_release);
            s->last_credit_tick.store(monotonic_ticks(),std::memory_order_release);
            s->credit_ready.store(true,std::memory_order_release);
            {std::lock_guard<std::mutex> lock(s->tx_mutex);}
            s->tx_cv.notify_one();return;
        }
        u47::Header hdr;
        if(!u47::decode(p,size_t(n),hdr)||hdr.type!=u47::RX_DATA||hdr.stream!=0) {++s->bad;return;}
        if(hdr.pkt_seq<expected_pkt||hdr.sample_seq<expected_sample) {++s->bad;return;}
        if(hdr.sample_seq>expected_sample)s->rx_gaps.fetch_add(hdr.sample_seq-expected_sample,std::memory_order_relaxed);
        expected_sample=hdr.sample_seq+hdr.nsamples;expected_pkt=hdr.pkt_seq+1;
        if(full){s->host_drops.fetch_add(1,std::memory_order_relaxed);return;}
        auto &m=s->rx.meta[h%s->rx.count];
        std::swap(m.slot,slot);
        m.seq=hdr.sample_seq;m.n=hdr.nsamples;m.status=uint32_t(hdr.format_status>>8);
        s->rx_samples.fetch_add(hdr.nsamples,std::memory_order_relaxed);s->rx_packets.fetch_add(1,std::memory_order_relaxed);
        s->rx.head.store(h+1,std::memory_order_release);
    };
    if(s->rio.rq) {
        auto &rio=s->rio;
        RioResult batch[128];
        auto last=std::chrono::steady_clock::now();
        while(s->running) {
            ULONG n=rio.api.dequeue(rio.rcq,batch,128);
            if(n==RIO_CORRUPT_CQ) {io_failed(s,WSAEINVAL);break;}
            if(!n) {
                if(std::chrono::steady_clock::now()-last<std::chrono::microseconds(80)) {_mm_pause();continue;}
                if(int e=rio.api.notify(rio.rcq)) {io_failed(s,e);break;}
                auto ready=WSAWaitForMultipleEvents(2,events,FALSE,WSA_INFINITE,FALSE);
                if(ready==WSA_WAIT_EVENT_0)break;
                if(ready!=WSA_WAIT_EVENT_0+1) {io_failed(s,WSAGetLastError());break;}
                continue;
            }
            last=std::chrono::steady_clock::now();
            for(ULONG i=0;i<n;++i) {
                auto &r=batch[i];
                if(r.status) {io_failed(s,r.status);return;}
                uint32_t slot=uint32_t(r.request);
                auto h=s->rx.head.load(std::memory_order_relaxed);
                bool full=h-s->rx.tail.load(std::memory_order_acquire)>=s->rx.count;
                // Swap the completed slot with a free one only for data.
                // Credit, rejected and dropped datagrams recycle immediately.
                accept(s->rx.memory+slot*STRIDE+32,r.bytes,h,full,slot);
                if(!rio.post_rx(slot)) {io_failed(s,WSAGetLastError());return;}
            }
            if(!rio.commit_rx()) {io_failed(s,WSAGetLastError());return;}
        }
        return;
    }
    while(s->running) {
        DWORD ready=WSAWaitForMultipleEvents(2,events,FALSE,WSA_INFINITE,FALSE);
        if(ready==WSA_WAIT_EVENT_0||!s->running)break;
        if(ready!=WSA_WAIT_EVENT_0+1) {s->error=WSAGetLastError();continue;}
        WSANETWORKEVENTS network_events{};
        if(WSAEnumNetworkEvents(s->sock,s->socket_event,&network_events)==SOCKET_ERROR) {
            s->error=WSAGetLastError();continue;
        }
        if(network_events.lNetworkEvents&FD_WRITE)s->tx_cv.notify_one();
        if(!(network_events.lNetworkEvents&FD_READ))continue;
        for(;;) {
            uint64_t h=s->rx.head.load(std::memory_order_relaxed);
            bool full=h-s->rx.tail.load(std::memory_order_acquire)>=s->rx.count;
            uint8_t *p=full?discard.data():s->rx.packet(h);
            int n=recv(s->sock,reinterpret_cast<char*>(p),int(discard.size()),0);
            if(n==SOCKET_ERROR) {
                int e=WSAGetLastError();
                if(e!=WSAEWOULDBLOCK){s->error=e;if(e!=WSAENETDOWN)s->status.fetch_or(U47_STATUS_STALLED,std::memory_order_acq_rel);}
                break;
            }
            uint32_t slot=uint32_t(h%s->rx.count);
            accept(p,n,h,full,slot);
        }
    }
}

extern "C" {
void u47_default_config(u47_config *c) {
    if(!c)return;
    std::memset(c,0,sizeof(*c));c->struct_bytes=sizeof(*c);c->abi=U47_ABI;
    c->peer_ip="127.0.0.1";c->peer_port=9102;c->queue_blocks=4096;c->socket_bytes=64u*1024u*1024u;
    c->target_buffer_bytes=128*1024*1024;c->tx_cpu=c->rx_cpu=-1;
}
int u47_open(const u47_config *c,u47_session **out) {
    return u47_open_paced(c,out,0,-1);
}
int u47_open_paced(const u47_config *c,u47_session **out,int wide,double tx_gbps) {
    if(!out)return U47_INVALID;
    *out=nullptr;
    if(tx_gbps==-1)tx_gbps=wide?24.0:18.5;
    if((wide!=0&&wide!=1)||!std::isfinite(tx_gbps)||tx_gbps<0||
       (!wide&&tx_gbps==0)||tx_gbps>(wide?40.0:18.5))return U47_INVALID;
    if(!c||c->struct_bytes!=sizeof(*c)||c->abi!=U47_ABI||!c->peer_ip||!c->peer_port||
       c->queue_blocks<2||c->queue_blocks>65536||c->target_buffer_bytes<8160||
       bool(c->custom_alloc)!=bool(c->custom_free))return U47_INVALID;
    WSADATA w{};if(WSAStartup(MAKEWORD(2,2),&w))return U47_IO;
    std::unique_ptr<u47_session> s(new(std::nothrow)u47_session);
    if(!s){WSACleanup();return U47_IO;}s->cfg=*c;s->owns_wsa=true;
    s->bytes_per_second=tx_gbps*125000000.0;
    // Leave at least half the 128 KiB receive FIFO for traffic already in flight.
    s->burst_bytes=std::min(65536.0,(wide?8:4)*MAX_FRAME);
    if(!s->cfg.custom_alloc){s->cfg.custom_alloc=default_alloc;s->cfg.custom_free=default_free;}
    try {
        sockaddr_in peer{};peer.sin_family=AF_INET;peer.sin_port=htons(c->peer_port);
        if(inet_pton(AF_INET,c->peer_ip,&peer.sin_addr)!=1)return U47_INVALID;
        const char *choice=std::getenv("U47_IO");
        const bool loopback=(ntohl(peer.sin_addr.s_addr)>>24)==127;
        const bool prefer_rio=choice?std::strcmp(choice,"event")&&(!loopback||!std::strcmp(choice,"rio")):!loopback;
        for(Queue *q:{&s->tx,&s->rx}) {
            q->count=c->queue_blocks;q->meta.resize(q->count);
            auto extra=prefer_rio&&q==&s->rx?std::min(q->count,4096u):0;
            q->memory=static_cast<uint8_t*>(s->cfg.custom_alloc(STRIDE*(q->count+extra),64,c->allocator_context));
            if(!q->memory||(reinterpret_cast<uintptr_t>(q->memory)&63))return U47_IO;
        }
        sockaddr_in local{};local.sin_family=AF_INET;local.sin_port=htons(c->local_port);
        s->socket_event=WSACreateEvent();s->stop_event=WSACreateEvent();
        if(s->socket_event==WSA_INVALID_EVENT||s->stop_event==WSA_INVALID_EVENT)return U47_IO;
        auto open_socket=[&](bool registered) {
            s->sock=WSASocketW(AF_INET,SOCK_DGRAM,IPPROTO_UDP,nullptr,0,
                               WSA_FLAG_OVERLAPPED|(registered?WSA_FLAG_REGISTERED_IO:0));
            if(s->sock==INVALID_SOCKET)return false;
            int bytes=int(c->socket_bytes);
            return !setsockopt(s->sock,SOL_SOCKET,SO_SNDBUF,reinterpret_cast<char*>(&bytes),sizeof(bytes))&&
                   !setsockopt(s->sock,SOL_SOCKET,SO_RCVBUF,reinterpret_cast<char*>(&bytes),sizeof(bytes))&&
                   !bind(s->sock,reinterpret_cast<sockaddr*>(&local),sizeof(local))&&
                   !connect(s->sock,reinterpret_cast<sockaddr*>(&peer),sizeof(peer));
        };
        int fallback=0;
        if(prefer_rio&&(!open_socket(true)||!s->rio.open(s->sock,s->socket_event,s->tx,s->rx))) {
            fallback=WSAGetLastError();
            if(s->sock!=INVALID_SOCKET)closesocket(s->sock);
            s->sock=INVALID_SOCKET;s->rio.close();
        }
        if(!s->rio.rq) {
            if(!open_socket(false))return U47_IO;
            if(WSAEventSelect(s->sock,s->socket_event,FD_READ|FD_WRITE)==SOCKET_ERROR)return U47_IO;
        }
        if(std::getenv("U47_IO_TRACE"))
            std::fprintf(stderr,"TRANSPORT io=%s depth=%u fallback_error=%d\n",
                         s->rio.rq?"rio":"event",s->rio.rq?s->rio.depth:0,fallback);
        int len=sizeof(int);
        getsockopt(s->sock,SOL_SOCKET,SO_SNDBUF,reinterpret_cast<char*>(&s->send_buffer),&len);
        len=sizeof(int);getsockopt(s->sock,SOL_SOCKET,SO_RCVBUF,reinterpret_cast<char*>(&s->recv_buffer),&len);
        if(!acquire_timer_resolution())return U47_IO;
        s->timer_lease=true;
        s->running=true;s->rx_thread=std::thread(receive,s.get());s->tx_thread=std::thread(transmit,s.get());
    }catch(...){return U47_IO;}
    *out=s.release();return U47_OK;
}
void u47_close(u47_session *s){delete s;}
int u47_acquire_tx_block(u47_session *s,u47_block *b) {
    if(!s||!b||s->tx_lease)return U47_INVALID;
    uint64_t h=s->tx.head.load(std::memory_order_relaxed);
    if(h-s->tx.tail.load(std::memory_order_acquire)>=s->tx.count)return U47_AGAIN;
    *b={s->tx.data(h),s->next_tx_seq,0,0,U47_MAX_SAMPLES,0};s->tx_lease=true;return U47_OK;
}
int u47_commit_tx_block(u47_session *s,const u47_block *b) {
    if(!s||!b||!s->tx_lease)return U47_INVALID;
    uint64_t h=s->tx.head.load();
    if(b->data!=s->tx.data(h)||!b->nsamples||b->nsamples>U47_MAX_SAMPLES||b->nsamples%8||b->sample_seq!=s->next_tx_seq)return U47_INVALID;
    s->tx.meta[h%s->tx.count]={b->sample_seq,b->nsamples,b->status};
    s->next_tx_seq+=b->nsamples;s->tx_lease=false;
    const bool was_empty=(h==s->tx.tail.load(std::memory_order_acquire));
    s->tx.head.store(h+1,std::memory_order_release);
    if(!s->rio.rq||was_empty) {
        if(was_empty){std::lock_guard<std::mutex> lock(s->tx_mutex);}
        s->tx_cv.notify_one();
    }
    return U47_OK;
}
int u47_acquire_rx_block(u47_session *s,u47_block *b) {
    if(!s||!b||s->rx_lease)return U47_INVALID;
    uint64_t t=s->rx.tail.load();
    if(t==s->rx.head.load(std::memory_order_acquire))return U47_AGAIN;
    auto m=s->rx.meta[t%s->rx.count];*b={s->rx.memory+STRIDE*m.slot+64,m.seq,m.n,m.status,U47_MAX_SAMPLES,0};s->rx_lease=true;return U47_OK;
}
int u47_release_rx_block(u47_session *s) {
    if(!s||!s->rx_lease)return U47_INVALID;
    s->rx_lease=false;s->rx.tail.fetch_add(1,std::memory_order_release);return U47_OK;
}
int u47_get_stats(u47_session *s,u47_stats *v) {
    if(!s||!v)return U47_INVALID;
    *v={s->tx_packets.load(),s->rx_packets.load(),s->tx_samples.load(),s->rx_samples.load(),
        s->host_drops.load(),s->rx_gaps.load(),s->bad.load(),s->consumed.load(),s->free_bytes.load(),s->level.load(),
        s->tx.size(),s->rx.size(),s->underflow.load(),s->overflow.load(),s->seq_err.load(),s->status.load(),
        s->send_buffer,s->recv_buffer,s->error.load(),0};return U47_OK;
}
int u47_write_sc16(u47_session *s,const int16_t *p,uint32_t n,uint64_t seq) {
    if(!p||!n||n>2040||n%8)return U47_INVALID;
    u47_block b{};int r=u47_acquire_tx_block(s,&b);if(r)return r;
    if(seq!=b.sample_seq){s->tx_lease=false;return U47_INVALID;}
    std::memcpy(b.data,p,n*4);b.nsamples=n;return u47_commit_tx_block(s,&b);
}
int u47_read_sc16(u47_session *s,int16_t *p,uint32_t cap,uint32_t *n,uint64_t *seq,uint32_t *st) {
    if(!p||!n||!seq||!st)return U47_INVALID;
    u47_block b{};int r=u47_acquire_rx_block(s,&b);if(r)return r;
    if(cap<b.nsamples){s->rx_lease=false;return U47_INVALID;}
    std::memcpy(p,b.data,b.nsamples*4);*n=b.nsamples;*seq=b.sample_seq;*st=b.status;return u47_release_rx_block(s);
}
}
