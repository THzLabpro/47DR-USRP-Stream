#include "stream_protocol.hpp"
#include "usrp47dr_stream.h"
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstddef>
#include <string>
#include <thread>
#include <chrono>
static_assert(U47_ABI==0x00010000u,"ABI version must remain v1");
static_assert(sizeof(u47_config)==72,"u47_config ABI size changed");
static_assert(offsetof(u47_config,struct_bytes)==0&&offsetof(u47_config,abi)==4&&offsetof(u47_config,peer_ip)==8&&
              offsetof(u47_config,peer_port)==16&&offsetof(u47_config,local_port)==18&&offsetof(u47_config,queue_blocks)==20&&
              offsetof(u47_config,socket_bytes)==24&&offsetof(u47_config,target_buffer_bytes)==32&&
              offsetof(u47_config,tx_cpu)==40&&offsetof(u47_config,rx_cpu)==44&&offsetof(u47_config,custom_alloc)==48&&
              offsetof(u47_config,custom_free)==56&&offsetof(u47_config,allocator_context)==64,"u47_config ABI offsets changed");
static_assert(sizeof(u47_block)==32&&offsetof(u47_block,data)==0&&offsetof(u47_block,sample_seq)==8&&
              offsetof(u47_block,nsamples)==16&&offsetof(u47_block,status)==20&&
              offsetof(u47_block,capacity_samples)==24&&offsetof(u47_block,reserved)==28,"u47_block ABI changed");
static_assert(sizeof(u47_stats)==128&&offsetof(u47_stats,tx_packets)==0&&offsetof(u47_stats,rx_packets)==8&&
              offsetof(u47_stats,tx_samples)==16&&offsetof(u47_stats,rx_samples)==24&&
              offsetof(u47_stats,host_queue_drops)==32&&offsetof(u47_stats,rx_sequence_gaps)==40&&
              offsetof(u47_stats,malformed_packets)==48&&offsetof(u47_stats,consumed_samples)==56&&
              offsetof(u47_stats,ddr_free_bytes)==64&&offsetof(u47_stats,ddr_level_bytes)==72&&
              offsetof(u47_stats,tx_queue_blocks)==80&&offsetof(u47_stats,rx_queue_blocks)==88&&
              offsetof(u47_stats,underflow_cnt)==96&&offsetof(u47_stats,overflow_cnt)==100&&
              offsetof(u47_stats,seq_err_cnt)==104&&offsetof(u47_stats,status)==108&&
              offsetof(u47_stats,actual_send_buffer)==112&&offsetof(u47_stats,actual_receive_buffer)==116&&
              offsetof(u47_stats,last_socket_error)==120&&offsetof(u47_stats,reserved)==124,"u47_stats ABI offsets changed");
#define CHECK(x) do {++checks;if(!(x)){std::fprintf(stderr,"FAIL line %d\n",__LINE__);return 1;}} while(0)
static int run_peer(unsigned port,const std::string& mode,double seconds) {
    WSADATA data{};if(WSAStartup(MAKEWORD(2,2),&data))return 2;
    SOCKET sock=socket(AF_INET,SOCK_DGRAM,IPPROTO_UDP);if(sock==INVALID_SOCKET){WSACleanup();return 2;}
    int receive_bytes=64*1024*1024;setsockopt(sock,SOL_SOCKET,SO_RCVBUF,reinterpret_cast<char*>(&receive_bytes),sizeof(receive_bytes));
    sockaddr_in bind_address{};bind_address.sin_family=AF_INET;bind_address.sin_addr.s_addr=htonl(INADDR_LOOPBACK);bind_address.sin_port=htons(uint16_t(port));
    if(bind(sock,reinterpret_cast<sockaddr*>(&bind_address),sizeof(bind_address))==SOCKET_ERROR){closesocket(sock);WSACleanup();return 2;}
    std::printf("PEER_READY port=%u mode=%s\n",port,mode.c_str());std::fflush(stdout);
    sockaddr_in client{};int client_bytes=sizeof(client);bool have_client=false;uint32_t snapshot=0,packets=0;uint64_t rx_sequence=0;
    auto begin=std::chrono::steady_clock::now(),next_rate=begin;
    uint8_t input[9000],credit_packet[u47::CREDIT_BYTES],output[32+u47::PAYLOAD];
    while(std::chrono::duration<double>(std::chrono::steady_clock::now()-begin).count()<seconds) {
        int n=recvfrom(sock,reinterpret_cast<char*>(input),sizeof(input),0,reinterpret_cast<sockaddr*>(&client),&client_bytes);
        if(n==SOCKET_ERROR)continue;
        have_client=true;u47::Credit credit;u47::Header header;
        if(u47::decode_credit(input,size_t(n),credit))continue;
        if(!u47::decode(input,size_t(n),header))continue;
        if(header.type==u47::STOP)break;
        if(header.type==u47::HELLO) {
            u47::Credit initial;initial.free_bytes=64*1024*1024;initial.snapshot=++snapshot;
            u47::encode_credit(credit_packet,initial);
            sendto(sock,reinterpret_cast<const char*>(credit_packet),sizeof(credit_packet),0,reinterpret_cast<sockaddr*>(&client),client_bytes);
            continue;
        }
        if(header.type!=u47::TX_DATA)continue;
        if(mode=="stall4"&&packets>=4)continue;
        if(mode=="rate2m") {
            next_rate+=std::chrono::microseconds(1020);
            std::this_thread::sleep_until(next_rate);
        }
        ++packets;
        u47::Credit response;response.consumed=header.sample_seq+header.nsamples;
        if(mode=="stall4"){response.free_bytes=0;response.level_bytes=32768;}
        else response.free_bytes=64*1024*1024;
        response.snapshot=++snapshot;u47::encode_credit(credit_packet,response);
        sendto(sock,reinterpret_cast<const char*>(credit_packet),sizeof(credit_packet),0,reinterpret_cast<sockaddr*>(&client),client_bytes);
        u47::Header rx;rx.type=u47::RX_DATA;rx.nsamples=header.nsamples;rx.pkt_seq=rx_sequence++;
        rx.sample_seq=header.sample_seq;u47::encode(output,rx);
        std::memcpy(output+u47::HEADER,input+u47::HEADER,size_t(header.nsamples)*4);
        sendto(sock,reinterpret_cast<const char*>(output),int(u47::HEADER+size_t(header.nsamples)*4),0,
               reinterpret_cast<sockaddr*>(&client),client_bytes);
    }
    std::printf("PEER_DONE packets=%u\n",packets);
    closesocket(sock);WSACleanup();return have_client?0:3;
}
int main(int argc,char **argv) {
    if(argc==5&&std::string(argv[1])=="--peer") {
        return run_peer(unsigned(std::strtoul(argv[2],nullptr,10)),argv[3],std::strtod(argv[4],nullptr));
    }
    if(argc!=1){std::fprintf(stderr,"Usage: test_native.exe [--peer port fast|stall4|rate2m seconds]\n");return 2;}
    unsigned checks=0;uint8_t p[8192]{};u47::Header h;
    h.nsamples=2040;h.pkt_seq=0xfedcba9876543210ull;h.sample_seq=0x1020304050607080ull;
    u47::encode(p,h);u47::Header decoded;
    CHECK(u47::decode(p,sizeof(p),decoded));CHECK(decoded.pkt_seq==h.pkt_seq);
    CHECK(decoded.sample_seq==h.sample_seq);CHECK(p[0]==0x53&&p[1]==0x47&&p[8]==0x10);
    CHECK(!u47::decode(p,8191,decoded));p[2]=2;CHECK(!u47::decode(p,sizeof(p),decoded));p[2]=1;
    h.nsamples=1;u47::encode(p,h);CHECK(!u47::decode(p,36,decoded));
    u47::Credit c;c.free_bytes=0x80000000ull;c.consumed=0x100000001ull;c.snapshot=0xffffffff;
    u47::encode_credit(p,c);u47::Credit d;CHECK(u47::decode_credit(p,48,d));CHECK(d.consumed==c.consumed);
    CHECK(!u47::decode_credit(p,47,d));c.level_bytes=1;u47::encode_credit(p,c);CHECK(!u47::decode_credit(p,48,d));
    CHECK(u47::prbs_word(1)!=u47::prbs_word(2));
    u47_config cfg;u47_default_config(&cfg);u47_session *s=nullptr;
    CHECK(cfg.abi==U47_ABI);CHECK(cfg.queue_blocks==4096);CHECK(cfg.socket_bytes==64u*1024u*1024u);
    CHECK(u47_open(nullptr,&s)==U47_INVALID);
    cfg.queue_blocks=1;CHECK(u47_open(&cfg,&s)==U47_INVALID);
    cfg.queue_blocks=8;cfg.peer_ip="invalid";CHECK(u47_open(&cfg,&s)==U47_INVALID);
    CHECK(u47_release_rx_block(nullptr)==U47_INVALID);CHECK(u47_get_stats(nullptr,nullptr)==U47_INVALID);
    std::printf("NATIVE_TEST_PASS checks=%u\n",checks);return 0;
}
