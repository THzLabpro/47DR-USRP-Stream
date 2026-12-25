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
struct Metadata {uint64_t seq=0;uint32_t n=0,status=0;};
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
void tune_thread(int32_t cpu) {
    SetThreadPriority(GetCurrentThread(),THREAD_PRIORITY_ABOVE_NORMAL);
    if(cpu>=0 && cpu<int32_t(sizeof(DWORD_PTR)*8))SetThreadAffinityMask(GetCurrentThread(),DWORD_PTR(1)<<cpu);
}
int64_t monotonic_ticks() {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}
}

struct u47_session {
    SOCKET sock=INVALID_SOCKET;u47_config cfg{};Queue tx,rx;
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
            uint8_t stop[32];u47::Header h;h.type=u47::STOP;u47::encode(stop,h);
            send(sock,reinterpret_cast<char*>(stop),32,0);
            closesocket(sock);
        }
        if(socket_event!=WSA_INVALID_EVENT)WSACloseEvent(socket_event);
        if(stop_event!=WSA_INVALID_EVENT)WSACloseEvent(stop_event);
        if(tx.memory)cfg.custom_free(tx.memory,cfg.allocator_context);
        if(rx.memory)cfg.custom_free(rx.memory,cfg.allocator_context);
        if(timer_lease)release_timer_resolution();
        if(owns_wsa)WSACleanup();
    }
};

static void transmit(u47_session *s) {
    tune_thread(s->cfg.tx_cpu);uint64_t packet_seq=0;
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
            u47::Credit c;
            if(u47::decode_credit(p,size_t(n),c)) {
                if(c.stream!=0||(have_credit&&int32_t(c.snapshot-snapshot)<=0))continue;
                if(c.consumed>s->tx_samples.load(std::memory_order_acquire)) {++s->bad;continue;}
                if(have_credit&&c.consumed<s->consumed.load(std::memory_order_acquire)) {++s->bad;continue;}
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
                s->tx_cv.notify_one();continue;
            }
            u47::Header hdr;
            if(!u47::decode(p,size_t(n),hdr)||hdr.type!=u47::RX_DATA||hdr.stream!=0) {++s->bad;continue;}
            if(hdr.pkt_seq<expected_pkt||hdr.sample_seq<expected_sample) {++s->bad;continue;}
            if(hdr.sample_seq>expected_sample)s->rx_gaps.fetch_add(hdr.sample_seq-expected_sample,std::memory_order_relaxed);
            expected_sample=hdr.sample_seq+hdr.nsamples;expected_pkt=hdr.pkt_seq+1;
            if(full){s->host_drops.fetch_add(1,std::memory_order_relaxed);continue;}
            s->rx.meta[h%s->rx.count]={hdr.sample_seq,hdr.nsamples,uint32_t(hdr.format_status>>8)};
            s->rx_samples.fetch_add(hdr.nsamples,std::memory_order_relaxed);s->rx_packets.fetch_add(1,std::memory_order_relaxed);
            s->rx.head.store(h+1,std::memory_order_release);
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
        for(Queue *q:{&s->tx,&s->rx}) {
            q->count=c->queue_blocks;q->meta.resize(q->count);
            q->memory=static_cast<uint8_t*>(s->cfg.custom_alloc(STRIDE*q->count,64,c->allocator_context));
            if(!q->memory||(reinterpret_cast<uintptr_t>(q->memory)&63))return U47_IO;
        }
        s->sock=socket(AF_INET,SOCK_DGRAM,IPPROTO_UDP);if(s->sock==INVALID_SOCKET)return U47_IO;
        int bytes=int(c->socket_bytes);
        if(setsockopt(s->sock,SOL_SOCKET,SO_SNDBUF,reinterpret_cast<char*>(&bytes),sizeof(bytes))==SOCKET_ERROR||
           setsockopt(s->sock,SOL_SOCKET,SO_RCVBUF,reinterpret_cast<char*>(&bytes),sizeof(bytes))==SOCKET_ERROR)return U47_IO;
        sockaddr_in local{};local.sin_family=AF_INET;local.sin_port=htons(c->local_port);
        if(bind(s->sock,reinterpret_cast<sockaddr*>(&local),sizeof(local)))return U47_IO;
        sockaddr_in peer{};peer.sin_family=AF_INET;peer.sin_port=htons(c->peer_port);
        if(inet_pton(AF_INET,c->peer_ip,&peer.sin_addr)!=1||connect(s->sock,reinterpret_cast<sockaddr*>(&peer),sizeof(peer)))return U47_INVALID;
        s->socket_event=WSACreateEvent();s->stop_event=WSACreateEvent();
        if(s->socket_event==WSA_INVALID_EVENT||s->stop_event==WSA_INVALID_EVENT)return U47_IO;
        if(WSAEventSelect(s->sock,s->socket_event,FD_READ|FD_WRITE)==SOCKET_ERROR)return U47_IO;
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
    if(was_empty){std::lock_guard<std::mutex> lock(s->tx_mutex);}
    s->tx_cv.notify_one();return U47_OK;
}
int u47_acquire_rx_block(u47_session *s,u47_block *b) {
    if(!s||!b||s->rx_lease)return U47_INVALID;
    uint64_t t=s->rx.tail.load();
    if(t==s->rx.head.load(std::memory_order_acquire))return U47_AGAIN;
    auto m=s->rx.meta[t%s->rx.count];*b={s->rx.data(t),m.seq,m.n,m.status,U47_MAX_SAMPLES,0};s->rx_lease=true;return U47_OK;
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
