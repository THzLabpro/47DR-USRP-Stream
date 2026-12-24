`timescale 1ns/1ps
`default_nettype none
module ddr_bandwidth_top(
    input wire  c0_sys_clk_p,
    input wire  c0_sys_clk_n,
    output wire [16 : 0] c0_ddr4_adr,
    output wire [1 : 0] c0_ddr4_ba,
    output wire [0 : 0] c0_ddr4_cke,
    output wire [0 : 0] c0_ddr4_cs_n,
    inout wire [3 : 0] c0_ddr4_dm_dbi_n,
    inout wire [31 : 0] c0_ddr4_dq,
    inout wire [3 : 0] c0_ddr4_dqs_c,
    inout wire [3 : 0] c0_ddr4_dqs_t,
    output wire [0 : 0] c0_ddr4_odt,
    output wire [0 : 0] c0_ddr4_bg,
    output wire  c0_ddr4_reset_n,
    output wire  c0_ddr4_act_n,
    output wire [0 : 0] c0_ddr4_ck_c,
    output wire [0 : 0] c0_ddr4_ck_t,
    input wire pl_clk_p,input wire pl_clk_n,
    output wire [1:0] led
);
    wire  c0_init_calib_complete;
    wire  dbg_clk;
    wire [511 : 0] dbg_bus;
    wire  c0_ddr4_ui_clk;
    wire  c0_ddr4_ui_clk_sync_rst;
    wire [30 : 0] c0_ddr4_s_axi_awaddr;
    wire [7 : 0] c0_ddr4_s_axi_awlen;
    wire [2 : 0] c0_ddr4_s_axi_awsize;
    wire [1 : 0] c0_ddr4_s_axi_awburst;
    wire  c0_ddr4_s_axi_awvalid;
    wire  c0_ddr4_s_axi_awready;
    wire [255 : 0] c0_ddr4_s_axi_wdata;
    wire [31 : 0] c0_ddr4_s_axi_wstrb;
    wire  c0_ddr4_s_axi_wlast;
    wire  c0_ddr4_s_axi_wvalid;
    wire  c0_ddr4_s_axi_wready;
    wire  c0_ddr4_s_axi_bready;
    wire [3 : 0] c0_ddr4_s_axi_bid;
    wire [1 : 0] c0_ddr4_s_axi_bresp;
    wire  c0_ddr4_s_axi_bvalid;
    wire [30 : 0] c0_ddr4_s_axi_araddr;
    wire [7 : 0] c0_ddr4_s_axi_arlen;
    wire [2 : 0] c0_ddr4_s_axi_arsize;
    wire [1 : 0] c0_ddr4_s_axi_arburst;
    wire  c0_ddr4_s_axi_arvalid;
    wire  c0_ddr4_s_axi_arready;
    wire  c0_ddr4_s_axi_rready;
    wire  c0_ddr4_s_axi_rlast;
    wire  c0_ddr4_s_axi_rvalid;
    wire [1 : 0] c0_ddr4_s_axi_rresp;
    wire [3 : 0] c0_ddr4_s_axi_rid;
    wire [255 : 0] c0_ddr4_s_axi_rdata;
    wire reference_clock;
    IBUFDS reset_clock_buffer(.I(pl_clk_p),.IB(pl_clk_n),.O(reference_clock));
    reg [9:0] reset_counter=0;
    wire power_on_reset=!reset_counter[9];
    always @(posedge reference_clock)if(!reset_counter[9])reset_counter<=reset_counter+1'b1;
    wire clk=c0_ddr4_ui_clk;
    wire rst=c0_ddr4_ui_clk_sync_rst;
    wire [255:0] input_data,output_data;
    wire input_ready,output_valid,running;
    (* mark_debug="true" *) wire [31:0] axi_error_count;
    (* mark_debug="true" *) wire [31:0] level_bytes,free_bytes;
    (* mark_debug="true" *) wire [63:0] consumed_samples;
    (* mark_debug="true" *) reg [31:0] compare_error_count=0;
    (* mark_debug="true" *) reg [63:0] written_bytes=0,read_bytes=0;
    (* mark_debug="true" *) reg [63:0] window_written_bytes=0,window_read_bytes=0;
    reg [63:0] source_word=0,expected_word=0;
    reg [63:0] previous_written=0,previous_read=0;
    reg [28:0] window_cycles=0;
    reg [7:0] packet_beat=0;
    genvar lane;
    generate for(lane=0;lane<4;lane=lane+1)begin
        assign input_data[lane*64+:64]=source_word+lane;
    end endgenerate
    wire accept=c0_init_calib_complete&&input_ready;
    always @(posedge clk)begin
        if(rst)begin source_word<=0;expected_word<=0;written_bytes<=0;read_bytes<=0;
            compare_error_count<=0;packet_beat<=0;window_cycles<=0;previous_written<=0;previous_read<=0;
            window_written_bytes<=0;window_read_bytes<=0;end
        else begin
            if(accept)begin source_word<=source_word+4;written_bytes<=written_bytes+32;
                packet_beat<=(packet_beat==254)?0:packet_beat+1'b1;end
            if(output_valid)begin
                expected_word<=expected_word+4;read_bytes<=read_bytes+32;
                if(output_data!=={expected_word+64'd3,expected_word+64'd2,expected_word+64'd1,expected_word})
                    compare_error_count<=compare_error_count+1'b1;
            end
            if(window_cycles==299999999)begin
                window_cycles<=0;window_written_bytes<=written_bytes-previous_written;
                window_read_bytes<=read_bytes-previous_read;previous_written<=written_bytes;previous_read<=read_bytes;
            end else window_cycles<=window_cycles+1'b1;
        end
    end
    assign led={compare_error_count!=0||axi_error_count!=0,c0_init_calib_complete};
    stream_axi_ring #(.ADDR_WIDTH(31)) ring_i(
        .clk(clk),.rst(rst),.enable(1'b1),.calibrated(c0_init_calib_complete),
        .start_watermark_bytes(32'd67108864),.s_data(input_data),.s_valid(c0_init_calib_complete),
        .s_ready(input_ready),.s_last(packet_beat==254),.m_data(output_data),.m_valid(output_valid),
        .m_ready(1'b1),.running(running),.axi_error_cnt(axi_error_count),
        .level_bytes(level_bytes),.free_bytes(free_bytes),.consumed_samples(consumed_samples),
        .axi_awaddr(c0_ddr4_s_axi_awaddr),
        .axi_awlen(c0_ddr4_s_axi_awlen),
        .axi_awsize(c0_ddr4_s_axi_awsize),
        .axi_awburst(c0_ddr4_s_axi_awburst),
        .axi_awvalid(c0_ddr4_s_axi_awvalid),
        .axi_awready(c0_ddr4_s_axi_awready),
        .axi_wdata(c0_ddr4_s_axi_wdata),
        .axi_wstrb(c0_ddr4_s_axi_wstrb),
        .axi_wlast(c0_ddr4_s_axi_wlast),
        .axi_wvalid(c0_ddr4_s_axi_wvalid),
        .axi_wready(c0_ddr4_s_axi_wready),
        .axi_bresp(c0_ddr4_s_axi_bresp),
        .axi_bvalid(c0_ddr4_s_axi_bvalid),
        .axi_bready(c0_ddr4_s_axi_bready),
        .axi_araddr(c0_ddr4_s_axi_araddr),
        .axi_arlen(c0_ddr4_s_axi_arlen),
        .axi_arsize(c0_ddr4_s_axi_arsize),
        .axi_arburst(c0_ddr4_s_axi_arburst),
        .axi_arvalid(c0_ddr4_s_axi_arvalid),
        .axi_arready(c0_ddr4_s_axi_arready),
        .axi_rdata(c0_ddr4_s_axi_rdata),
        .axi_rresp(c0_ddr4_s_axi_rresp),
        .axi_rlast(c0_ddr4_s_axi_rlast),
        .axi_rvalid(c0_ddr4_s_axi_rvalid),
        .axi_rready(c0_ddr4_s_axi_rready)
    );
    pl_ddr4 memory_i(
        .c0_init_calib_complete(c0_init_calib_complete),
        .dbg_clk(dbg_clk),
        .c0_sys_clk_p(c0_sys_clk_p),
        .c0_sys_clk_n(c0_sys_clk_n),
        .dbg_bus(dbg_bus),
        .c0_ddr4_adr(c0_ddr4_adr),
        .c0_ddr4_ba(c0_ddr4_ba),
        .c0_ddr4_cke(c0_ddr4_cke),
        .c0_ddr4_cs_n(c0_ddr4_cs_n),
        .c0_ddr4_dm_dbi_n(c0_ddr4_dm_dbi_n),
        .c0_ddr4_dq(c0_ddr4_dq),
        .c0_ddr4_dqs_c(c0_ddr4_dqs_c),
        .c0_ddr4_dqs_t(c0_ddr4_dqs_t),
        .c0_ddr4_odt(c0_ddr4_odt),
        .c0_ddr4_bg(c0_ddr4_bg),
        .c0_ddr4_reset_n(c0_ddr4_reset_n),
        .c0_ddr4_act_n(c0_ddr4_act_n),
        .c0_ddr4_ck_c(c0_ddr4_ck_c),
        .c0_ddr4_ck_t(c0_ddr4_ck_t),
        .c0_ddr4_ui_clk(c0_ddr4_ui_clk),
        .c0_ddr4_ui_clk_sync_rst(c0_ddr4_ui_clk_sync_rst),
        .c0_ddr4_aresetn(!c0_ddr4_ui_clk_sync_rst),
        .c0_ddr4_s_axi_awid('0),
        .c0_ddr4_s_axi_awaddr(c0_ddr4_s_axi_awaddr),
        .c0_ddr4_s_axi_awlen(c0_ddr4_s_axi_awlen),
        .c0_ddr4_s_axi_awsize(c0_ddr4_s_axi_awsize),
        .c0_ddr4_s_axi_awburst(c0_ddr4_s_axi_awburst),
        .c0_ddr4_s_axi_awlock('0),
        .c0_ddr4_s_axi_awcache('0),
        .c0_ddr4_s_axi_awprot('0),
        .c0_ddr4_s_axi_awqos('0),
        .c0_ddr4_s_axi_awvalid(c0_ddr4_s_axi_awvalid),
        .c0_ddr4_s_axi_awready(c0_ddr4_s_axi_awready),
        .c0_ddr4_s_axi_wdata(c0_ddr4_s_axi_wdata),
        .c0_ddr4_s_axi_wstrb(c0_ddr4_s_axi_wstrb),
        .c0_ddr4_s_axi_wlast(c0_ddr4_s_axi_wlast),
        .c0_ddr4_s_axi_wvalid(c0_ddr4_s_axi_wvalid),
        .c0_ddr4_s_axi_wready(c0_ddr4_s_axi_wready),
        .c0_ddr4_s_axi_bready(c0_ddr4_s_axi_bready),
        .c0_ddr4_s_axi_bid(c0_ddr4_s_axi_bid),
        .c0_ddr4_s_axi_bresp(c0_ddr4_s_axi_bresp),
        .c0_ddr4_s_axi_bvalid(c0_ddr4_s_axi_bvalid),
        .c0_ddr4_s_axi_arid('0),
        .c0_ddr4_s_axi_araddr(c0_ddr4_s_axi_araddr),
        .c0_ddr4_s_axi_arlen(c0_ddr4_s_axi_arlen),
        .c0_ddr4_s_axi_arsize(c0_ddr4_s_axi_arsize),
        .c0_ddr4_s_axi_arburst(c0_ddr4_s_axi_arburst),
        .c0_ddr4_s_axi_arlock('0),
        .c0_ddr4_s_axi_arcache('0),
        .c0_ddr4_s_axi_arprot('0),
        .c0_ddr4_s_axi_arqos('0),
        .c0_ddr4_s_axi_arvalid(c0_ddr4_s_axi_arvalid),
        .c0_ddr4_s_axi_arready(c0_ddr4_s_axi_arready),
        .c0_ddr4_s_axi_rready(c0_ddr4_s_axi_rready),
        .c0_ddr4_s_axi_rlast(c0_ddr4_s_axi_rlast),
        .c0_ddr4_s_axi_rvalid(c0_ddr4_s_axi_rvalid),
        .c0_ddr4_s_axi_rresp(c0_ddr4_s_axi_rresp),
        .c0_ddr4_s_axi_rid(c0_ddr4_s_axi_rid),
        .c0_ddr4_s_axi_rdata(c0_ddr4_s_axi_rdata),
        .sys_rst(power_on_reset)
    );
endmodule
`default_nettype wire
