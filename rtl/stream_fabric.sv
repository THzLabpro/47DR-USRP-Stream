`timescale 1ns/1ps
`default_nettype none
// Streaming datapath. Configuration and exported status use eth_clk.
// STOP prevents new AXI transactions, waits for accepted transactions to finish,
// and retains statistics. Only a later explicit clear/start resets the pipeline.
module stream_fabric #(parameter ADDR_WIDTH=31,parameter RX_SLOTS=128)(
    input wire eth_clk,input wire eth_rst,input wire ddr_clk,input wire ddr_rst,
    input wire dac_clk,input wire adc_clk,input wire rf_rst,input wire adc_rst,input wire calibrated,
    input wire enable,input wire clear_stream,input wire stop_request,
    input wire tx_enable=1'b1,input wire rx_enable=1'b1,
    input wire session_active,input wire net_tx_idle=1'b1,
    input wire digital_loopback,input wire stop_on_gap,input wire [1:0] rate_mode,
    input wire [31:0] start_watermark,
    input wire [255:0] tx_data,input wire [31:0] tx_keep,input wire tx_valid,
    output wire tx_ready,input wire tx_last,
    output wire [255:0] rx_data,output wire [31:0] rx_keep,output wire rx_valid,
    input wire rx_ready,output wire rx_last,
    output wire [255:0] dac_data,output wire dac_valid,input wire dac_ready,
    input wire [255:0] adc_data,input wire adc_valid,
    output wire running,output wire halted,output wire armed,output wire busy,output wire ddr_idle,
    output wire [31:0] underflow_cnt,overflow_cnt,seq_err_cnt,axi_error_cnt,
    output wire [31:0] malformed_cnt,
    output wire [31:0] level_bytes,free_bytes,output wire [63:0] consumed_samples,
    output wire [ADDR_WIDTH-1:0] axi_awaddr,output wire [7:0] axi_awlen,
    output wire [2:0] axi_awsize,output wire [1:0] axi_awburst,
    output wire axi_awvalid,input wire axi_awready,
    output wire [255:0] axi_wdata,output wire [31:0] axi_wstrb,
    output wire axi_wlast,axi_wvalid,input wire axi_wready,
    input wire [1:0] axi_bresp,input wire axi_bvalid,output wire axi_bready,
    output wire [ADDR_WIDTH-1:0] axi_araddr,output wire [7:0] axi_arlen,
    output wire [2:0] axi_arsize,output wire [1:0] axi_arburst,
    output wire axi_arvalid,input wire axi_arready,
    input wire [255:0] axi_rdata,input wire [1:0] axi_rresp,
    input wire axi_rlast,axi_rvalid,output wire axi_rready
);
    localparam RESET=0,STOPPED=1,ACTIVE=2,DRAIN=3;
    reg [1:0] state=RESET;
    reg [7:0] reset_cycles=0;
    reg stopped_by_peer=0;
    wire [2:0] ring_state_eth;
    wire ingress_halted;
    reg pipeline_arst=1;
    always @(posedge eth_clk)pipeline_arst<=eth_rst||state==RESET;
    reg eth_pipe_rst=1'b1;
    reg ddr_pipe_rst=1'b1,dac_pipe_rst=1'b1,adc_pipe_rst=1'b1;
    wire ddr_request_rst,dac_request_rst,adc_request_rst;
    always @(posedge eth_clk)eth_pipe_rst<=eth_rst||state==RESET;
    stream_reset_sync dr(.clk(ddr_clk),.arst(pipeline_arst),.rst(ddr_request_rst));
    stream_reset_sync tr(.clk(dac_clk),.arst(pipeline_arst),.rst(dac_request_rst));
    stream_reset_sync rr(.clk(adc_clk),.arst(pipeline_arst),.rst(adc_request_rst));
    // Local reset inputs already belong to their destination clock domains.
    always @(posedge ddr_clk)ddr_pipe_rst<=ddr_request_rst||ddr_rst;
    always @(posedge dac_clk)dac_pipe_rst<=dac_request_rst||rf_rst;
    always @(posedge adc_clk)adc_pipe_rst<=adc_request_rst||adc_rst;
    assign armed=state==ACTIVE&&!stopped_by_peer;
    assign busy=state!=STOPPED;
    assign running=state==ACTIVE&&(!tx_enable||ring_state_eth[2])&&(!rx_enable||session_active);
    assign halted=ingress_halted||stopped_by_peer;
    always @(posedge eth_clk)begin
        if(eth_rst)begin state<=RESET;reset_cycles<=0;stopped_by_peer<=0;end
        else begin
            if(!enable)stopped_by_peer<=0;
            if(stop_request||ingress_halted)stopped_by_peer<=1;
            case(state)
                RESET:begin
                    reset_cycles<=reset_cycles+1'b1;
                    if(reset_cycles==127)begin state<=enable?ACTIVE:STOPPED;reset_cycles<=0;end
                end
                STOPPED:if(clear_stream||(enable&&!stopped_by_peer))begin state<=RESET;reset_cycles<=0;end
                ACTIVE:if(!enable||stop_request||stopped_by_peer||ingress_halted)state<=DRAIN;
                DRAIN:if(ring_state_eth[1:0]==2'b01&&net_tx_idle)state<=STOPPED;
            endcase
        end
    end
    // DRAIN acknowledgement includes the disabled ring enable bit. Observing
    // idle before the stop request crosses the clock domain is insufficient.
    wire [35:0] ddr_config;
    stream_cdc_snapshot #(.WIDTH(36)) cfg_ddr(.src_clk(eth_clk),
        .src_data({state==ACTIVE&&tx_enable,3'b000,start_watermark}),.dest_clk(ddr_clk),.dest_data(ddr_config));
    wire ring_enable=ddr_config[35]&&!ddr_pipe_rst;
    wire [6:0] dac_config,adc_config;
    wire [6:0] rf_config={tx_enable,rx_enable,running,digital_loopback,rate_mode,armed};
    stream_cdc_snapshot #(.WIDTH(7)) cfg_dac(.src_clk(eth_clk),.src_data(rf_config),.dest_clk(dac_clk),.dest_data(dac_config));
    stream_cdc_snapshot #(.WIDTH(7)) cfg_adc(.src_clk(eth_clk),.src_data(rf_config),.dest_clk(adc_clk),.dest_data(adc_config));
    wire [255:0] ingress_data;wire ingress_valid,ingress_ready,ingress_last;
    wire ingress_s_ready;
    assign tx_ready=armed&&tx_enable&&ingress_s_ready;
    wire [31:0] ingress_malformed;wire [63:0] ingress_expected;
    assign malformed_cnt=ingress_malformed;
    stream_ingress ingress_i(.clk(eth_clk),.rst(eth_pipe_rst),.stop_on_gap(stop_on_gap),
        .s_data(tx_data),.s_keep(tx_keep),.s_valid(tx_valid&&armed&&tx_enable),.s_ready(ingress_s_ready),.s_last(tx_last),
        .m_data(ingress_data),.m_valid(ingress_valid),.m_ready(ingress_ready),.m_last(ingress_last),
        .seq_err_cnt(seq_err_cnt),.malformed_cnt(ingress_malformed),.halted(ingress_halted),.expected_sample(ingress_expected));
    wire [31:0] ingress_skid_keep;wire [255:0] ingress_skid_data;
    wire ingress_skid_valid,ingress_skid_ready,ingress_skid_last;
    wire [256:0] ring_input;wire ring_input_valid,ring_input_ready;
    stream_axis_skid #(.DATA_WIDTH(256),.KEEP_WIDTH(32),.USER_WIDTH(1)) ingress_skid_i(
        .clk(eth_clk),.rst(eth_pipe_rst),.s_data(ingress_data),.s_keep(32'hffffffff),
        .s_valid(ingress_valid&&armed),.s_ready(ingress_ready),.s_last(ingress_last),.s_user(1'b0),
        .m_data(ingress_skid_data),.m_keep(ingress_skid_keep),.m_valid(ingress_skid_valid),
        .m_ready(ingress_skid_ready),.m_last(ingress_skid_last),.m_user());
    stream_async_fifo #(.WIDTH(257),.DEPTH(4096),.SYNC_RST(1)) ingress_cdc(
        .rst(eth_pipe_rst),.s_clk(eth_clk),.s_data({ingress_skid_last,ingress_skid_data}),
        .s_valid(ingress_skid_valid&&armed),.s_ready(ingress_skid_ready),.m_clk(ddr_clk),
        .m_data(ring_input),.m_valid(ring_input_valid),.m_ready(ring_input_ready));
    wire [255:0] ring_output;wire ring_output_valid,ring_output_ready,ring_running,ring_idle;
    assign ddr_idle=ring_idle&&!ring_enable;
    wire [ADDR_WIDTH:0] ring_level,ring_free;
    wire [63:0] ring_consumed;wire [31:0] ring_errors;
    stream_axi_ring #(.ADDR_WIDTH(ADDR_WIDTH)) ring_i(
        .clk(ddr_clk),.rst(ddr_pipe_rst),.enable(ring_enable),.calibrated(calibrated),
        .start_watermark_bytes(ddr_config[ADDR_WIDTH:0]),
        .s_data(ring_input[255:0]),.s_last(ring_input[256]),.s_valid(ring_input_valid),.s_ready(ring_input_ready),
        .m_data(ring_output),.m_valid(ring_output_valid),.m_ready(ring_output_ready),
        .running(ring_running),.idle(ring_idle),.axi_error_cnt(ring_errors),
        .level_bytes(ring_level),.free_bytes(ring_free),.consumed_samples(ring_consumed),
        .axi_awaddr(axi_awaddr),.axi_awlen(axi_awlen),.axi_awsize(axi_awsize),.axi_awburst(axi_awburst),
        .axi_awvalid(axi_awvalid),.axi_awready(axi_awready),.axi_wdata(axi_wdata),.axi_wstrb(axi_wstrb),
        .axi_wlast(axi_wlast),.axi_wvalid(axi_wvalid),.axi_wready(axi_wready),
        .axi_bresp(axi_bresp),.axi_bvalid(axi_bvalid),.axi_bready(axi_bready),
        .axi_araddr(axi_araddr),.axi_arlen(axi_arlen),.axi_arsize(axi_arsize),.axi_arburst(axi_arburst),
        .axi_arvalid(axi_arvalid),.axi_arready(axi_arready),.axi_rdata(axi_rdata),.axi_rresp(axi_rresp),
        .axi_rlast(axi_rlast),.axi_rvalid(axi_rvalid),.axi_rready(axi_rready));
    stream_cdc_snapshot #(.WIDTH(3)) ring_status(.src_clk(ddr_clk),
        .src_data({ring_running,ring_enable,ring_idle}),.dest_clk(eth_clk),.dest_data(ring_state_eth));
    wire [95:0] memory_status;
    wire [31:0] ring_level32=ring_level,ring_free32=ring_free;
    stream_cdc_snapshot #(.WIDTH(96)) memory_snapshot(.src_clk(ddr_clk),
        .src_data({ring_errors,ring_level32,ring_free32}),.dest_clk(eth_clk),.dest_data(memory_status));
    assign {axi_error_cnt,level_bytes,free_bytes}=memory_status;
    wire [255:0] play_input,play_data;wire play_input_valid,play_input_ready,play_valid,play_ready;
    stream_async_fifo #(.WIDTH(256),.DEPTH(4096),.SYNC_RST(1)) playout_cdc(
        .rst(ddr_pipe_rst),.s_clk(ddr_clk),.s_data(ring_output),.s_valid(ring_output_valid),.s_ready(ring_output_ready),
        .m_clk(dac_clk),.m_data(play_input),.m_valid(play_input_valid),.m_ready(play_input_ready),.m_level(play_level));
    wire [12:0] play_level;
    reg play_primed=0;
    always @(posedge dac_clk)begin
        if(dac_pipe_rst||!dac_config[4]||!dac_config[0]||!dac_config[6])play_primed<=0;
        else if(play_level>=16)play_primed<=1;
    end
    wire [63:0] output_timeline,zero_samples;wire [31:0] underflows;
    reg [63:0] real_consumed=0;
    always @(posedge dac_clk)if(dac_pipe_rst)real_consumed<=0;
        else if(play_input_valid&&play_input_ready)real_consumed<=real_consumed+8;
    stream_playout playout_i(.clk(dac_clk),.rst(dac_pipe_rst),.running(dac_config[4]&&dac_config[0]&&dac_config[6]&&play_primed),
        .s_data(play_input),.s_valid(play_input_valid),.s_ready(play_input_ready),
        .m_data(play_data),.m_valid(play_valid),.m_ready(play_ready),
        .sample_seq(output_timeline),.underflow_cnt(underflows),.zero_samples(zero_samples));
    wire interpolation_ready,loop_ready;
    wire [255:0] interpolated_data;wire interpolated_valid;
    assign dac_valid=interpolated_valid&&dac_config[4]&&dac_config[0]&&dac_config[6]&&!dac_pipe_rst;
    // The RFDC hardware latches tdata even when tvalid is low.
    assign dac_data=dac_valid?interpolated_data:256'd0;
    assign play_ready=interpolation_ready&&(!dac_config[3]||!dac_config[5]||loop_ready);
    stream_rate_chain #(.INTERPOLATE(1)) tx_rate_i(.clk(dac_clk),.rst(dac_pipe_rst),.mode(dac_config[2:1]),
        .s_data(play_data),.s_valid(play_valid&&(!dac_config[3]||!dac_config[5]||loop_ready)),.s_ready(interpolation_ready),
        .m_data(interpolated_data),.m_valid(interpolated_valid),.m_ready(dac_ready));
    wire [255:0] loop_data;wire loop_valid;
    stream_async_fifo #(.WIDTH(256),.DEPTH(1024),.SYNC_RST(1)) digital_loop_cdc(
        .rst(dac_pipe_rst),.s_clk(dac_clk),.s_data(play_data),.s_valid(play_valid&&play_ready&&dac_config[3]&&dac_config[5]),
        .s_ready(loop_ready),.m_clk(adc_clk),.m_data(loop_data),.m_valid(loop_valid),.m_ready(adc_config[3]&&adc_config[0]&&adc_config[5]));
    wire [255:0] decimated_data;wire decimated_valid,decimator_ready;
    stream_rate_chain #(.INTERPOLATE(0)) rx_rate_i(.clk(adc_clk),.rst(adc_pipe_rst),.mode(adc_config[2:1]),
        .s_data(adc_data),.s_valid(adc_valid&&adc_config[4]&&adc_config[0]&&adc_config[5]&&!adc_config[3]),.s_ready(decimator_ready),
        .m_data(decimated_data),.m_valid(decimated_valid),.m_ready(1'b1));
    // Keep the non-stallable ADC source separate from packet/network pressure.
    // eth_clk drains this CDC unconditionally, including whole-packet drops.
    wire [255:0] adc_rx_data;wire adc_rx_valid,adc_rx_ready;
    stream_async_fifo #(.WIDTH(256),.DEPTH(1024),.SYNC_RST(1)) adc_rx_cdc(
        .rst(adc_pipe_rst),.s_clk(adc_clk),.s_data(adc_config[3]?loop_data:decimated_data),
        .s_valid(adc_config[5]&&(adc_config[3]?(loop_valid&&adc_config[0]):decimated_valid)),
        .s_ready(adc_rx_ready),.m_clk(eth_clk),.m_data(adc_rx_data),.m_valid(adc_rx_valid),.m_ready(1'b1));
    wire [31:0] overflows;wire [63:0] source_samples;
    wire packet_valid;
    stream_rx_packet_fifo #(.PACKET_SLOTS(RX_SLOTS)) rx_packet_i(.clk(eth_clk),.rst(eth_pipe_rst),
        .s_data(adc_rx_data),.s_valid(adc_rx_valid),
        .status_flags({seq_err_cnt!=0,overflow_cnt!=0,underflow_cnt!=0}),
        .m_data(rx_data),.m_keep(rx_keep),.m_valid(packet_valid),.m_ready(rx_ready&&rx_enable),.m_last(rx_last),
        .overflow_cnt(overflows),.occupied_packets(),.source_samples(source_samples));
    assign rx_valid=packet_valid&&rx_enable;
    assign overflow_cnt=overflows;
    wire [95:0] playback_status;
    stream_cdc_snapshot #(.WIDTH(96)) playback_snapshot(.src_clk(dac_clk),
        .src_data({underflows,real_consumed}),.dest_clk(eth_clk),.dest_data(playback_status));
    assign {underflow_cnt,consumed_samples}=playback_status;
endmodule
`default_nettype wire
