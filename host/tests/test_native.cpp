#include "stream_protocol.hpp"
#include "usrp47dr_stream.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#define CHECK(x) do {++checks;if(!(x)){std::fprintf(stderr,"FAIL line %d\n",__LINE__);return 1;}} while(0)
int main() {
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
    CHECK(cfg.abi==U47_ABI);CHECK(u47_open(nullptr,&s)==U47_INVALID);
    cfg.queue_blocks=1;CHECK(u47_open(&cfg,&s)==U47_INVALID);
    cfg.queue_blocks=8;cfg.peer_ip="invalid";CHECK(u47_open(&cfg,&s)==U47_INVALID);
    CHECK(u47_release_rx_block(nullptr)==U47_INVALID);CHECK(u47_get_stats(nullptr,nullptr)==U47_INVALID);
    std::printf("NATIVE_TEST_PASS checks=%u\n",checks);return 0;
}
