#pragma once
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstring>
namespace u47 {
constexpr uint16_t MAGIC = 0x4753;
constexpr uint8_t VERSION = 1;
enum Type : uint8_t { TX_DATA=1, RX_DATA=2, CREDIT_STAT=3, HELLO=4, STOP=5 };
constexpr size_t HEADER=32, CREDIT_BYTES=48, MAX_SAMPLES=2040, PAYLOAD=8160;
inline uint64_t get(const uint8_t *p, size_t n) {
    uint64_t v=0; for(size_t i=0;i<n;++i) v |= uint64_t(p[i])<<(i*8); return v;
}
inline void put(uint8_t *p, uint64_t v, size_t n) {
    for(size_t i=0;i<n;++i) p[i]=uint8_t(v>>(i*8));
}
struct Header {
    uint8_t type=TX_DATA; uint16_t stream=0, nsamples=0;
    uint64_t pkt_seq=0, sample_seq=0, format_status=1;
};
inline void encode(uint8_t *p,const Header& h) {
    put(p,MAGIC,2);p[2]=VERSION;p[3]=h.type;
    put(p+4,h.stream,2);put(p+6,h.nsamples,2);put(p+8,h.pkt_seq,8);
    put(p+16,h.sample_seq,8);put(p+24,h.format_status,8);
}
inline bool decode(const uint8_t *p,size_t n,Header& h) {
    if(n<HEADER || get(p,2)!=MAGIC || p[2]!=VERSION) return false;
    h.type=p[3];h.stream=uint16_t(get(p+4,2));h.nsamples=uint16_t(get(p+6,2));
    h.pkt_seq=get(p+8,8);h.sample_seq=get(p+16,8);h.format_status=get(p+24,8);
    if(h.type==TX_DATA || h.type==RX_DATA)
        return h.nsamples>0 && h.nsamples<=MAX_SAMPLES && h.nsamples%8==0 && n==HEADER+size_t(h.nsamples)*4
               && (h.format_status&0xff)==1;
    return (h.type==HELLO || h.type==STOP) && n==HEADER && h.nsamples==0;
}
struct Credit {
    uint16_t stream=0; uint64_t consumed=0, free_bytes=0, level_bytes=0;
    uint32_t underflow=0, overflow=0, seq_err=0, snapshot=0;
};
inline void encode_credit(uint8_t *p,const Credit& c) {
    std::memset(p,0,CREDIT_BYTES);put(p,MAGIC,2);p[2]=VERSION;p[3]=CREDIT_STAT;
    put(p+4,c.stream,2);put(p+8,c.consumed,8);put(p+16,c.free_bytes,8);
    put(p+24,c.level_bytes,8);put(p+32,c.underflow,4);put(p+36,c.overflow,4);
    put(p+40,c.seq_err,4);put(p+44,c.snapshot,4);
}
inline bool decode_credit(const uint8_t *p,size_t n,Credit& c) {
    if(n!=CREDIT_BYTES || get(p,2)!=MAGIC || p[2]!=VERSION || p[3]!=CREDIT_STAT || get(p+6,2))return false;
    c.stream=uint16_t(get(p+4,2));c.consumed=get(p+8,8);c.free_bytes=get(p+16,8);
    c.level_bytes=get(p+24,8);c.underflow=uint32_t(get(p+32,4));
    c.overflow=uint32_t(get(p+36,4));c.seq_err=uint32_t(get(p+40,4));c.snapshot=uint32_t(get(p+44,4));
    return c.free_bytes<=0x80000000ull && c.level_bytes<=0x80000000ull
        && c.free_bytes+c.level_bytes<=0x80000000ull;
}
inline uint64_t prbs_word(uint64_t index) {
    // Stateless SplitMix64 test pattern. No cryptographic use.
    uint64_t z=index+0x9e3779b97f4a7c15ull;
    z=(z^(z>>30))*0xbf58476d1ce4e5b9ull;
    z=(z^(z>>27))*0x94d049bb133111ebull;return z^(z>>31);
}
}
