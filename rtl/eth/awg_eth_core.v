`default_nettype none
`timescale 1ns/1ps

// =============================================================
// 模組：awg_eth_core
// 功能：QSFP2 40GbE MAC、frame FIFO 與 AWG UDP app 介面的整合頂層
// 時鐘/復位：MAC 輸出 clk_eth；rst_eth 為同步釋放的高有效復位
// 輸入：QSFP2 管腳、sys_reset 與 §4.1 UDP app TX
// 輸出：QSFP2 管腳、§4.1 UDP app RX、MAC lock/alignment 與狀態計數
// 關鍵參數：LOCAL_MAC/IP 與靜態 ARP 後備依照 doc/00_ETH_PLAN.md §3
// =============================================================
module awg_eth_core #(
    parameter [47:0] LOCAL_MAC = 48'h024741000002,
    parameter [31:0] LOCAL_IP = 32'hc0a82a02,
    parameter [31:0] STATIC_ARP_IP = 32'd0,
    parameter [47:0] STATIC_ARP_MAC = 48'd0,
    parameter integer RX_FIFO_DEPTH = 131072,
    parameter integer TX_FIFO_DEPTH = 65536,
    parameter integer UDP_CHECKSUM_PAYLOAD_FIFO_DEPTH = 32768
) (
    output wire       qsfp2_reset_n,
    output wire       qsfp2_lpmode,
    output wire       qsfp2_modsel_n,
    input wire wide_enable,input wire clear_peer,
    output wire wide_rx_hdr_valid,input wire wide_rx_hdr_ready,
    output wire [31:0] wide_rx_src_ip,output wire [15:0] wide_rx_src_port,wide_rx_length,
    output wire [255:0] wide_rx_payload_tdata,output wire [31:0] wide_rx_payload_tkeep,
    output wire wide_rx_payload_tvalid,input wire wide_rx_payload_tready,
    output wire wide_rx_payload_tlast,wide_rx_payload_tuser,
    output wire [31:0] wide_malformed_cnt,output wire [31:0] mac_rx_overflow_cnt,
    output wire rx_link_loss,
    input wire wide_tx_hdr_valid,output wire wide_tx_hdr_ready,
    input wire [31:0] wide_tx_dst_ip,input wire [15:0] wide_tx_dst_port,wide_tx_length,
    input wire [255:0] wide_tx_payload_tdata,input wire [31:0] wide_tx_payload_tkeep,
    input wire wide_tx_payload_tvalid,output wire wide_tx_payload_tready,
    input wire wide_tx_payload_tlast,wide_tx_payload_tuser,
    input wire static_arp_enable,
    input wire [31:0] static_peer_ip,
    input wire [47:0] static_peer_mac,
    input  wire       qsfp2_refclk_p,
    input  wire       qsfp2_refclk_n,
    input  wire [3:0] qsfp2_rx_p,
    input  wire [3:0] qsfp2_rx_n,
    output wire [3:0] qsfp2_tx_p,
    output wire [3:0] qsfp2_tx_n,

    input  wire       sys_reset,
    output wire       clk_eth,
    output wire       rst_eth,

    output wire         rx_hdr_valid,
    input  wire         rx_hdr_ready,
    output wire [31:0]  rx_src_ip,
    output wire [15:0]  rx_src_port,
    output wire [15:0]  rx_length,
    output wire [63:0]  rx_payload_tdata,
    output wire [7:0]   rx_payload_tkeep,
    output wire         rx_payload_tvalid,
    input  wire         rx_payload_tready,
    output wire         rx_payload_tlast,
    output wire         rx_payload_tuser,

    input  wire         tx_hdr_valid,
    output wire         tx_hdr_ready,
    input  wire [31:0]  tx_dst_ip,
    input  wire [15:0]  tx_dst_port,
    input  wire [15:0]  tx_length,
    input  wire [63:0]  tx_payload_tdata,
    input  wire [7:0]   tx_payload_tkeep,
    input  wire         tx_payload_tvalid,
    output wire         tx_payload_tready,
    input  wire         tx_payload_tlast,
    input  wire         tx_payload_tuser,

    output wire         bulk_rx_hdr_valid,
    input  wire         bulk_rx_hdr_ready,
    output wire [31:0]  bulk_rx_src_ip,
    output wire [15:0]  bulk_rx_src_port,
    output wire [15:0]  bulk_rx_length,
    output wire [63:0]  bulk_rx_payload_tdata,
    output wire [7:0]   bulk_rx_payload_tkeep,
    output wire         bulk_rx_payload_tvalid,
    input  wire         bulk_rx_payload_tready,
    output wire         bulk_rx_payload_tlast,
    output wire         bulk_rx_payload_tuser,

    input  wire         bulk_tx_hdr_valid,
    output wire         bulk_tx_hdr_ready,
    input  wire [31:0]  bulk_tx_dst_ip,
    input  wire [15:0]  bulk_tx_dst_port,
    input  wire [15:0]  bulk_tx_length,
    input  wire [63:0]  bulk_tx_payload_tdata,
    input  wire [7:0]   bulk_tx_payload_tkeep,
    input  wire         bulk_tx_payload_tvalid,
    output wire         bulk_tx_payload_tready,
    input  wire         bulk_tx_payload_tlast,
    input  wire         bulk_tx_payload_tuser,

    output wire         rx_gt_locked,
    output wire         rx_aligned,
    output wire [31:0]  rx_frames,
    output wire [31:0]  rx_udp_9100,
    output wire [31:0]  rx_udp_9101,
    output wire [31:0]  rx_udp_other,
    output wire [31:0]  rx_non_ip,
    output wire [31:0]  tx_frames
);

    localparam integer FRAME_DATA_WIDTH = 256;
    localparam integer FRAME_KEEP_WIDTH = 32;

    wire reference_clock;
    wire management_clock;
    wire management_locked;
    wire protocol_reset;
    wire protocol_tx_reset,protocol_rx_reset;
    wire management_request_reset,management_eth_reset,receive_eth_reset;
     reg [31:0] rx_fifo_overflow_count=0;
    reg mac_reset=1'b1;
    reg ethernet_reset=1'b1;
    stream_reset_sync management_reset_i(.clk(management_clock),.arst(sys_reset),.rst(management_request_reset));
    always @(posedge management_clock) mac_reset<=management_request_reset||!management_locked;
    stream_reset_sync management_eth_reset_i(.clk(clk_eth),.arst(mac_reset),.rst(management_eth_reset));
    stream_reset_sync receive_eth_reset_i(.clk(clk_eth),.arst(protocol_rx_reset),.rst(receive_eth_reset));
     always @(posedge clk_eth) ethernet_reset<=management_eth_reset||protocol_tx_reset;
     assign mac_rx_overflow_cnt=rx_fifo_overflow_count;
     assign rx_link_loss=receive_eth_reset;

    wire [255:0] mac_rx_tdata;
    wire [31:0] mac_rx_tkeep;
    wire mac_rx_tvalid;
    wire mac_rx_tlast;
    wire mac_rx_tuser;

    wire [255:0] mac_tx_tdata;
    wire [31:0] mac_tx_tkeep;
    wire mac_tx_tvalid;
    wire mac_tx_tready;
    wire mac_tx_tlast;
    wire mac_tx_tuser;

    wire [255:0] rx_fifo_tdata;
    wire [31:0] rx_fifo_tkeep;
    wire rx_fifo_tvalid;
    wire rx_fifo_tready;
    wire rx_fifo_tlast;
    wire rx_fifo_tuser;
    wire rx_fifo_overflow;
    wire rx_fifo_bad_frame;
    wire rx_fifo_good_frame;

    wire [255:0] port_tx_tdata;
    wire [31:0] port_tx_tkeep;
    wire port_tx_tvalid;
    wire port_tx_tready;
    wire port_tx_tlast;
    wire port_tx_tuser;

    wire [255:0] tx_fifo_tdata;
    wire [31:0] tx_fifo_tkeep;
    wire tx_fifo_tvalid;
    wire tx_fifo_tready;
    wire tx_fifo_tlast;
    wire tx_fifo_tuser;
    wire tx_fifo_overflow;
    wire tx_fifo_bad_frame;
    wire tx_fifo_good_frame;

    wire eth_arst_n;
    wire [4:0] mac_completion_status;

    demo_management_clock u_management_clock (
        .clk_in1(reference_clock), .clk_out1(management_clock),
        .reset(1'b0), .locked(management_locked)
    );

    optical_port2_exdes u_qsfp2_mac (
        .gt_rxp_in_0(qsfp2_rx_p[0]), .gt_rxn_in_0(qsfp2_rx_n[0]),
        .gt_txp_out_0(qsfp2_tx_p[0]), .gt_txn_out_0(qsfp2_tx_n[0]),
        .gt_rxp_in_1(qsfp2_rx_p[1]), .gt_rxn_in_1(qsfp2_rx_n[1]),
        .gt_txp_out_1(qsfp2_tx_p[1]), .gt_txn_out_1(qsfp2_tx_n[1]),
        .gt_rxp_in_2(qsfp2_rx_p[2]), .gt_rxn_in_2(qsfp2_rx_n[2]),
        .gt_txp_out_2(qsfp2_tx_p[2]), .gt_txn_out_2(qsfp2_tx_n[2]),
        .gt_rxp_in_3(qsfp2_rx_p[3]), .gt_rxn_in_3(qsfp2_rx_n[3]),
        .gt_txp_out_3(qsfp2_tx_p[3]), .gt_txn_out_3(qsfp2_tx_n[3]),
        .send_continuous_pkts_0(1'b0), .internal_loopback(1'b0),
        .external_tx_enable(1'b1), .external_tx_valid(mac_tx_tvalid),
        .external_tx_data(mac_tx_tdata), .external_tx_keep(mac_tx_tkeep),
        .external_tx_last(mac_tx_tlast), .external_tx_user(mac_tx_tuser),
        .external_tx_ready(mac_tx_tready), .external_rx_valid(mac_rx_tvalid),
        .external_rx_data(mac_rx_tdata), .external_rx_keep(mac_rx_tkeep),
        .external_rx_last(mac_rx_tlast), .external_rx_user(mac_rx_tuser),
        .rx_gt_locked_led(rx_gt_locked), .rx_aligned_led(rx_aligned),
        .completion_status(mac_completion_status),
        .sys_reset(mac_reset), .restart_tx_rx(1'b0),
        .gt_refclk_p(qsfp2_refclk_p), .gt_refclk_n(qsfp2_refclk_n),
        .reference_clock(reference_clock), .diagnostic_clock(),
        .diagnostic_levels(), .protocol_clock(clk_eth),
        .protocol_reset(protocol_reset), .protocol_tx_reset(protocol_tx_reset), .protocol_rx_reset(protocol_rx_reset), .dclk(management_clock)
    );

    assign qsfp2_reset_n = 1'b1;
    assign qsfp2_lpmode = 1'b0;
    assign qsfp2_modsel_n = 1'b0;

    assign rst_eth = ethernet_reset;

    axis_fifo #(
        .DEPTH(RX_FIFO_DEPTH), .DATA_WIDTH(FRAME_DATA_WIDTH),
        .KEEP_ENABLE(1), .KEEP_WIDTH(FRAME_KEEP_WIDTH), .LAST_ENABLE(1),
        .ID_ENABLE(0), .DEST_ENABLE(0), .USER_ENABLE(1), .USER_WIDTH(1),
        .FRAME_FIFO(1), .DROP_OVERSIZE_FRAME(1), .DROP_BAD_FRAME(1),
        .DROP_WHEN_FULL(1)
    ) u_rx_frame_fifo (
        .clk(clk_eth), .rst(receive_eth_reset),
        .s_axis_tdata(mac_rx_tdata), .s_axis_tkeep(mac_rx_tkeep),
        .s_axis_tvalid(mac_rx_tvalid), .s_axis_tready(),
        .s_axis_tlast(mac_rx_tlast), .s_axis_tid(8'd0), .s_axis_tdest(8'd0),
        .s_axis_tuser(mac_rx_tuser),
        .m_axis_tdata(rx_fifo_tdata), .m_axis_tkeep(rx_fifo_tkeep),
        .m_axis_tvalid(rx_fifo_tvalid), .m_axis_tready(rx_fifo_tready),
        .m_axis_tlast(rx_fifo_tlast), .m_axis_tid(), .m_axis_tdest(),
        .m_axis_tuser(rx_fifo_tuser), .pause_req(1'b0),
        .status_overflow(rx_fifo_overflow), .status_bad_frame(rx_fifo_bad_frame),
        .status_good_frame(rx_fifo_good_frame)
    );
    always @(posedge clk_eth)begin
        if(rst_eth)rx_fifo_overflow_count<=0;
        else if(rx_fifo_overflow)rx_fifo_overflow_count<=rx_fifo_overflow_count+1'b1;
    end

    wire [255:0] legacy_rx_tdata,legacy_tx_tdata,fast_tx_tdata;
    wire [31:0] legacy_rx_tkeep,legacy_tx_tkeep,fast_tx_tkeep;
    wire legacy_rx_tvalid,legacy_rx_tready,legacy_rx_tlast,legacy_rx_tuser;
    wire legacy_tx_tvalid,legacy_tx_tready,legacy_tx_tlast,legacy_tx_tuser;
    wire fast_tx_tvalid,fast_tx_tready,fast_tx_tlast,fast_tx_tuser;
    wire peer_valid;wire [31:0] peer_ip;wire [47:0] peer_mac;
    stream_mac_udp256_rx #(.LOCAL_MAC(LOCAL_MAC),.LOCAL_IP(LOCAL_IP)) wide_rx_i(
        .clk(clk_eth),.rst(rst_eth),.clear_peer(clear_peer),.fast_enable(wide_enable),
        .s_data(rx_fifo_tdata),.s_keep(rx_fifo_tkeep),.s_valid(rx_fifo_tvalid),
        .s_ready(rx_fifo_tready),.s_last(rx_fifo_tlast),.s_error(rx_fifo_tuser),
        .legacy_data(legacy_rx_tdata),.legacy_keep(legacy_rx_tkeep),.legacy_valid(legacy_rx_tvalid),
        .legacy_ready(legacy_rx_tready),.legacy_last(legacy_rx_tlast),.legacy_error(legacy_rx_tuser),
        .hdr_valid(wide_rx_hdr_valid),.hdr_ready(wide_rx_hdr_ready),.src_ip(wide_rx_src_ip),
        .src_port(wide_rx_src_port),.length(wide_rx_length),.m_data(wide_rx_payload_tdata),
        .m_keep(wide_rx_payload_tkeep),.m_valid(wide_rx_payload_tvalid),.m_ready(wide_rx_payload_tready),
        .m_last(wide_rx_payload_tlast),.m_error(wide_rx_payload_tuser),
        .peer_valid(peer_valid),.peer_ip(peer_ip),.peer_port(),.peer_mac(peer_mac),.malformed_cnt(wide_malformed_cnt));
    stream_mac_udp256_tx #(.LOCAL_MAC(LOCAL_MAC),.LOCAL_IP(LOCAL_IP)) wide_tx_i(
        .clk(clk_eth),.rst(rst_eth),.peer_valid(peer_valid),.peer_ip(peer_ip),.peer_mac(peer_mac),
        .static_enable(static_arp_enable),.static_ip(static_peer_ip),.static_mac(static_peer_mac),
        .hdr_valid(wide_tx_hdr_valid),.hdr_ready(wide_tx_hdr_ready),.dst_ip(wide_tx_dst_ip),
        .dst_port(wide_tx_dst_port),.length(wide_tx_length),.s_data(wide_tx_payload_tdata),
        .s_keep(wide_tx_payload_tkeep),.s_valid(wide_tx_payload_tvalid),.s_ready(wide_tx_payload_tready),
        .s_last(wide_tx_payload_tlast),.m_data(fast_tx_tdata),.m_keep(fast_tx_tkeep),
        .m_valid(fast_tx_tvalid),.m_ready(fast_tx_tready),.m_last(fast_tx_tlast),.m_error(fast_tx_tuser));
    stream_packet_mux tx_mux_i(.clk(clk_eth),.rst(rst_eth),
        .a_data(legacy_tx_tdata),.a_keep(legacy_tx_tkeep),.a_valid(legacy_tx_tvalid),
        .a_ready(legacy_tx_tready),.a_last(legacy_tx_tlast),.a_error(legacy_tx_tuser),
        .b_data(fast_tx_tdata),.b_keep(fast_tx_tkeep),.b_valid(fast_tx_tvalid),
        .b_ready(fast_tx_tready),.b_last(fast_tx_tlast),.b_error(fast_tx_tuser),
        .m_data(port_tx_tdata),.m_keep(port_tx_tkeep),.m_valid(port_tx_tvalid),
        .m_ready(port_tx_tready),.m_last(port_tx_tlast),.m_error(port_tx_tuser));

    awg_udp_port #(
        .LOCAL_MAC(LOCAL_MAC), .LOCAL_IP(LOCAL_IP),
        .STATIC_ARP_IP(STATIC_ARP_IP), .STATIC_ARP_MAC(STATIC_ARP_MAC),
        .UDP_CHECKSUM_PAYLOAD_FIFO_DEPTH(UDP_CHECKSUM_PAYLOAD_FIFO_DEPTH)
    ) u_udp_port (
        .static_arp_enable(static_arp_enable),
        .static_peer_ip(static_peer_ip), .static_peer_mac(static_peer_mac),
        .clk_eth(clk_eth), .rst_eth(rst_eth),
        .s_axis_tdata(legacy_rx_tdata), .s_axis_tkeep(legacy_rx_tkeep),
        .s_axis_tvalid(legacy_rx_tvalid), .s_axis_tready(legacy_rx_tready),
        .s_axis_tlast(legacy_rx_tlast), .s_axis_tuser(legacy_rx_tuser),
        .m_axis_tdata(legacy_tx_tdata), .m_axis_tkeep(legacy_tx_tkeep),
        .m_axis_tvalid(legacy_tx_tvalid), .m_axis_tready(legacy_tx_tready),
        .m_axis_tlast(legacy_tx_tlast), .m_axis_tuser(legacy_tx_tuser),
        .rx_hdr_valid(rx_hdr_valid), .rx_hdr_ready(rx_hdr_ready),
        .rx_src_ip(rx_src_ip), .rx_src_port(rx_src_port), .rx_length(rx_length),
        .rx_payload_tdata(rx_payload_tdata), .rx_payload_tkeep(rx_payload_tkeep),
        .rx_payload_tvalid(rx_payload_tvalid),
        .rx_payload_tready(rx_payload_tready),
        .rx_payload_tlast(rx_payload_tlast), .rx_payload_tuser(rx_payload_tuser),
        .tx_hdr_valid(tx_hdr_valid), .tx_hdr_ready(tx_hdr_ready),
        .tx_dst_ip(tx_dst_ip), .tx_dst_port(tx_dst_port), .tx_length(tx_length),
        .tx_payload_tdata(tx_payload_tdata), .tx_payload_tkeep(tx_payload_tkeep),
        .tx_payload_tvalid(tx_payload_tvalid),
        .tx_payload_tready(tx_payload_tready),
        .tx_payload_tlast(tx_payload_tlast), .tx_payload_tuser(tx_payload_tuser),
        .bulk_rx_hdr_valid(bulk_rx_hdr_valid),
        .bulk_rx_hdr_ready(bulk_rx_hdr_ready),
        .bulk_rx_src_ip(bulk_rx_src_ip), .bulk_rx_src_port(bulk_rx_src_port),
        .bulk_rx_length(bulk_rx_length),
        .bulk_rx_payload_tdata(bulk_rx_payload_tdata),
        .bulk_rx_payload_tkeep(bulk_rx_payload_tkeep),
        .bulk_rx_payload_tvalid(bulk_rx_payload_tvalid),
        .bulk_rx_payload_tready(bulk_rx_payload_tready),
        .bulk_rx_payload_tlast(bulk_rx_payload_tlast),
        .bulk_rx_payload_tuser(bulk_rx_payload_tuser),
        .bulk_tx_hdr_valid(bulk_tx_hdr_valid),
        .bulk_tx_hdr_ready(bulk_tx_hdr_ready),
        .bulk_tx_dst_ip(bulk_tx_dst_ip), .bulk_tx_dst_port(bulk_tx_dst_port),
        .bulk_tx_length(bulk_tx_length),
        .bulk_tx_payload_tdata(bulk_tx_payload_tdata),
        .bulk_tx_payload_tkeep(bulk_tx_payload_tkeep),
        .bulk_tx_payload_tvalid(bulk_tx_payload_tvalid),
        .bulk_tx_payload_tready(bulk_tx_payload_tready),
        .bulk_tx_payload_tlast(bulk_tx_payload_tlast),
        .bulk_tx_payload_tuser(bulk_tx_payload_tuser),
        .rx_frames(rx_frames), .rx_udp_9100(rx_udp_9100),
        .rx_udp_9101(rx_udp_9101), .rx_udp_other(rx_udp_other),
        .rx_non_ip(rx_non_ip), .tx_frames(tx_frames)
    );

    axis_fifo #(
        .DEPTH(TX_FIFO_DEPTH), .DATA_WIDTH(FRAME_DATA_WIDTH),
        .KEEP_ENABLE(1), .KEEP_WIDTH(FRAME_KEEP_WIDTH), .LAST_ENABLE(1),
        .ID_ENABLE(0), .DEST_ENABLE(0), .USER_ENABLE(1), .USER_WIDTH(1),
        .FRAME_FIFO(1), .DROP_OVERSIZE_FRAME(0), .DROP_BAD_FRAME(0),
        .DROP_WHEN_FULL(0)
    ) u_tx_frame_fifo (
        .clk(clk_eth), .rst(rst_eth),
        .s_axis_tdata(port_tx_tdata), .s_axis_tkeep(port_tx_tkeep),
        .s_axis_tvalid(port_tx_tvalid), .s_axis_tready(port_tx_tready),
        .s_axis_tlast(port_tx_tlast), .s_axis_tid(8'd0), .s_axis_tdest(8'd0),
        .s_axis_tuser(port_tx_tuser),
        .m_axis_tdata(tx_fifo_tdata), .m_axis_tkeep(tx_fifo_tkeep),
        .m_axis_tvalid(tx_fifo_tvalid), .m_axis_tready(tx_fifo_tready),
        .m_axis_tlast(tx_fifo_tlast), .m_axis_tid(), .m_axis_tdest(),
        .m_axis_tuser(tx_fifo_tuser), .pause_req(1'b0),
        .status_overflow(tx_fifo_overflow), .status_bad_frame(tx_fifo_bad_frame),
        .status_good_frame(tx_fifo_good_frame)
    );

    assign mac_tx_tdata = tx_fifo_tdata;
    assign mac_tx_tkeep = tx_fifo_tkeep;
    assign mac_tx_tvalid = tx_fifo_tvalid;
    assign mac_tx_tlast = tx_fifo_tlast;
    assign mac_tx_tuser = tx_fifo_tuser;
    assign tx_fifo_tready = mac_tx_tready;

endmodule

`default_nettype wire
