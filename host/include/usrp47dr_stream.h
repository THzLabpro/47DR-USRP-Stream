#ifndef USRP47DR_STREAM_H
#define USRP47DR_STREAM_H
#include <stdint.h>
#include <stddef.h>
#ifdef _WIN32
# ifdef U47_BUILD
#  define U47_API __declspec(dllexport)
# else
#  define U47_API __declspec(dllimport)
# endif
#else
# define U47_API
#endif
#ifdef __cplusplus
extern "C" {
#endif
#define U47_ABI 0x00010000u
#define U47_MAX_SAMPLES 2040u
#define U47_STATUS_UNDERFLOW 1u
#define U47_STATUS_OVERFLOW 2u
#define U47_STATUS_SEQUENCE 4u
#define U47_STATUS_STALLED 8u
#define U47_STATUS_CREDIT_TIMEOUT 16u
#define U47_OK 0
#define U47_AGAIN 1
#define U47_INVALID -1
#define U47_IO -2
#define U47_TIMEOUT -3
typedef void *(*u47_alloc_fn)(size_t bytes, size_t alignment, void *context);
typedef void (*u47_free_fn)(void *pointer, void *context);
typedef struct u47_config {
    uint32_t struct_bytes, abi;
    const char *peer_ip;
    uint16_t peer_port, local_port;
    uint32_t queue_blocks, socket_bytes;
    uint64_t target_buffer_bytes;
    int32_t tx_cpu, rx_cpu;
    u47_alloc_fn custom_alloc;
    u47_free_fn custom_free;
    void *allocator_context;
} u47_config;
typedef struct u47_block {
    void *data;
    uint64_t sample_seq;
    uint32_t nsamples, status;
    uint32_t capacity_samples, reserved;
} u47_block;
typedef struct u47_stats {
    uint64_t tx_packets, rx_packets, tx_samples, rx_samples;
    uint64_t host_queue_drops, rx_sequence_gaps, malformed_packets;
    uint64_t consumed_samples, ddr_free_bytes, ddr_level_bytes;
    uint64_t tx_queue_blocks, rx_queue_blocks;
    uint32_t underflow_cnt, overflow_cnt, seq_err_cnt, status;
    int32_t actual_send_buffer, actual_receive_buffer, last_socket_error;
    uint32_t reserved;
} u47_stats;
typedef struct u47_session u47_session;
U47_API void u47_default_config(u47_config *config);
U47_API int u47_open(const u47_config *config, u47_session **out);
/* Existing u47_open uses narrow auto. wide=0/1 selects defaults of 18.5/24
   Gb/s on the wire. tx_gbps=-1 selects auto, 0 is wide credit-only. */
U47_API int u47_open_paced(const u47_config *config, u47_session **out, int wide, double tx_gbps);
/* Close only after producer/consumer calls have returned. All leased views expire. */
U47_API void u47_close(u47_session *session);
/* Exactly one application producer and one application consumer per session.
   TX block length is 8..2040 samples, divisible by eight. */
U47_API int u47_acquire_tx_block(u47_session *session, u47_block *block);
U47_API int u47_commit_tx_block(u47_session *session, const u47_block *block);
U47_API int u47_acquire_rx_block(u47_session *session, u47_block *block);
U47_API int u47_release_rx_block(u47_session *session);
U47_API int u47_get_stats(u47_session *session, u47_stats *stats);
/* Copy helpers for MATLAB loadlibrary. The lease API above remains zero-copy. */
U47_API int u47_write_sc16(u47_session *, const int16_t *iq, uint32_t n, uint64_t seq);
U47_API int u47_read_sc16(u47_session *, int16_t *iq, uint32_t capacity,
                        uint32_t *n, uint64_t *seq, uint32_t *status);
#ifdef __cplusplus
}
#endif
#endif
