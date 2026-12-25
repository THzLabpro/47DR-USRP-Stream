`timescale 1ns/1ps
`default_nettype none
module stream_top(
    input wire  adc1_clk_clk_n,
    input wire  adc1_clk_clk_p,
    input wire  dac2_clk_clk_n,
    input wire  dac2_clk_clk_p,
    input wire  sysref_in_diff_n,
    input wire  sysref_in_diff_p,
    input wire  vin0_01_v_n,
    input wire  vin0_01_v_p,
    input wire  vin0_23_v_n,
    input wire  vin0_23_v_p,
    input wire  vin1_01_v_n,
    input wire  vin1_01_v_p,
    input wire  vin1_23_v_n,
    input wire  vin1_23_v_p,
    input wire  vin2_01_v_n,
    input wire  vin2_01_v_p,
    input wire  vin2_23_v_n,
    input wire  vin2_23_v_p,
    input wire  vin3_01_v_n,
    input wire  vin3_01_v_p,
    input wire  vin3_23_v_n,
    input wire  vin3_23_v_p,
    output wire  vout00_v_n,
    output wire  vout00_v_p,
    output wire  vout02_v_n,
    output wire  vout02_v_p,
    output wire  vout10_v_n,
    output wire  vout10_v_p,
    output wire  vout12_v_n,
    output wire  vout12_v_p,
    output wire  vout20_v_n,
    output wire  vout20_v_p,
    output wire  vout22_v_n,
    output wire  vout22_v_p,
    output wire  vout30_v_n,
    output wire  vout30_v_p,
    output wire  vout32_v_n,
    output wire  vout32_v_p,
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
    input wire pl_clk_p,input wire pl_clk_n,input wire pl_sysref_p,input wire pl_sysref_n,
    input wire qsfp2_refclk_p,input wire qsfp2_refclk_n,
    input wire [3:0] qsfp2_rx_p,qsfp2_rx_n,output wire [3:0] qsfp2_tx_p,qsfp2_tx_n,
    output wire qsfp2_reset_n,qsfp2_lpmode,qsfp2_modsel_n,
    output wire [1:0] led
);
    wire [0:0] adc_axis_resetn;
    wire  adc_capture_clk;
    wire  data_clk;
    wire  fclk_100m;
    wire [0:0] host_resetn;
    wire [127:0] m00_axis_tdata;
    wire  m00_axis_tready;
    wire  m00_axis_tvalid;
    wire [127:0] m01_axis_tdata;
    wire  m01_axis_tready;
    wire  m01_axis_tvalid;
    wire [127:0] m10_axis_tdata;
    wire  m10_axis_tready;
    wire  m10_axis_tvalid;
    wire [127:0] m11_axis_tdata;
    wire  m11_axis_tready;
    wire  m11_axis_tvalid;
    wire [127:0] m20_axis_tdata;
    wire  m20_axis_tready;
    wire  m20_axis_tvalid;
    wire [127:0] m21_axis_tdata;
    wire  m21_axis_tready;
    wire  m21_axis_tvalid;
    wire [127:0] m30_axis_tdata;
    wire  m30_axis_tready;
    wire  m30_axis_tvalid;
    wire [127:0] m31_axis_tdata;
    wire  m31_axis_tready;
    wire  m31_axis_tvalid;
    wire  pl_resetn0;
    wire [0:0] rf_resetn;
    wire [255:0] s00_axis_tdata;
    wire  s00_axis_tready;
    wire  s00_axis_tvalid;
    wire [255:0] s10_axis_tdata;
    wire  s10_axis_tready;
    wire  s10_axis_tvalid;
    wire [255:0] s20_axis_tdata;
    wire  s20_axis_tready;
    wire  s20_axis_tvalid;
    wire [255:0] s30_axis_tdata;
    wire  s30_axis_tready;
    wire  s30_axis_tvalid;
    wire  up_rack;
    wire [15:0] up_raddr;
    wire [31:0] up_rdata;
    wire  up_rreq;
    wire  up_wack;
    wire [15:0] up_waddr;
    wire [31:0] up_wdata;
    wire  up_wreq;
    wire  user_sysref_adc_0;
    wire  user_sysref_dac_0;
    wire  c0_init_calib_complete;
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
    wire reference_clock,sysref_raw;
    IBUFDS reference_i(.I(pl_clk_p),.IB(pl_clk_n),.O(reference_clock));
    IBUFDS sysref_i(.I(pl_sysref_p),.IB(pl_sysref_n),.O(sysref_raw));
    reg [11:0] reset_counter=0;
    reg power_on_reset=1;
    always @(posedge reference_clock)begin
        if(!reset_counter[11])reset_counter<=reset_counter+1'b1;
        if(reset_counter[11])power_on_reset<=0;
    end
    xpm_cdc_single #(.DEST_SYNC_FF(3),.SRC_INPUT_REG(0)) adc_sysref_i(
        .src_clk(1'b0),.src_in(sysref_raw),.dest_clk(adc_capture_clk),.dest_out(user_sysref_adc_0));
    xpm_cdc_single #(.DEST_SYNC_FF(3),.SRC_INPUT_REG(0)) dac_sysref_i(
        .src_clk(1'b0),.src_in(sysref_raw),.dest_clk(data_clk),.dest_out(user_sysref_dac_0));
    wire clk_eth,rst_eth,config_done;
    wire [1:0] ps_status;
    wire mb_alive,mb_busy,mb_busy_ps;
    wire [31:0] mb_req_cmd,mb_req_arg0,mb_req_arg1,mb_req_cmd_ps,mb_req_arg0_ps,mb_req_arg1_ps;
    wire [31:0] mb_commit_ps,mb_resp0_ps,mb_resp1_ps;
    wire [31:0] mb_commit,mb_resp0,mb_resp1;
    reg [95:0] mb_response_hold=0;
    always @(posedge fclk_100m)begin
        if(!host_resetn)mb_response_hold<=0;
        else if(mb_commit_ps[0])mb_response_hold<={mb_commit_ps,mb_resp0_ps,mb_resp1_ps};
    end
    stream_cdc_snapshot #(.WIDTH(97)) mb_request_i(.src_clk(clk_eth),
        .src_data({mb_busy,mb_req_cmd,mb_req_arg0,mb_req_arg1}),.dest_clk(fclk_100m),
        .dest_data({mb_busy_ps,mb_req_cmd_ps,mb_req_arg0_ps,mb_req_arg1_ps}));
    stream_cdc_snapshot #(.WIDTH(96)) mb_response_i(.src_clk(fclk_100m),
        .src_data(mb_response_hold),.dest_clk(clk_eth),.dest_data({mb_commit,mb_resp0,mb_resp1}));
    stream_cdc_snapshot #(.WIDTH(2)) ps_status_i(.src_clk(fclk_100m),.src_data({mb_alive,config_done}),
        .dest_clk(clk_eth),.dest_data(ps_status));
    wire calibrated_eth;
    xpm_cdc_single #(.DEST_SYNC_FF(3),.SRC_INPUT_REG(1)) calibration_cdc_i(
        .src_clk(c0_ddr4_ui_clk),.src_in(c0_init_calib_complete),.dest_clk(clk_eth),.dest_out(calibrated_eth));
    wire enable,clear_stream,digital_loopback,stop_on_gap,static_arp_enable;
    wire tx_enable,rx_enable,rx_link_loss,endpoint_tx_idle;
    wire [31:0] wide_rx_malformed_cnt,endpoint_malformed_cnt,ingress_malformed_cnt,mac_rx_overflow_cnt;
    wire wide_mode,bist_enable,bist_clear,bist_busy;wire [1:0] bist_mode;
    wire [63:0] bist_written_bytes,bist_read_bytes,bist_cycles,bist_window_written,bist_window_read;
    wire [31:0] bist_compare_errors,bist_axi_errors;
    wire [1:0] rate_mode;wire [31:0] start_watermark,static_peer_ip;wire [47:0] static_peer_mac;
    wire [31:0] credit_interval,credit_packets,credit_low_watermark,credit_high_watermark;
    wire running,halted,armed,busy,stop_request,force_credit,session_active;
    wire [31:0] underflow_cnt,overflow_cnt,seq_err_cnt,axi_error_cnt,level_bytes,free_bytes;
    wire [63:0] consumed_samples;
    wire [31:0] s_awaddr,s_wdata,s_araddr,s_rdata;wire [3:0] s_wstrb;
    wire s_awvalid,s_awready,s_wvalid,s_wready,s_bvalid,s_bready,s_arvalid,s_arready,s_rvalid,s_rready;
    wire [1:0] s_bresp,s_rresp;
    wire [255:0] stream_tx_data,stream_rx_data,dac_data,adc_data;
    wire [31:0] stream_tx_keep,stream_rx_keep;
    wire stream_tx_valid,stream_tx_ready,stream_tx_last,stream_rx_valid,stream_rx_ready,stream_rx_last;
    wire dac_valid,dac_ready;
    wire adc_paired_valid,adc_pair_fault,adc_pair_fault_eth,adc_pair_fault_sync;
    wire [31:0] adc_pair_errors_adc,adc_pair_errors;
    wire [2:0] pair_config;reg pair_clear_toggle=0,pair_enable_previous=0,pair_clear_seen=0;
    always @(posedge clk_eth)begin
        if(rst_eth)begin pair_clear_toggle<=0;pair_enable_previous<=0;end
        else begin
            pair_enable_previous<=enable;
            if(clear_stream||(enable&&!pair_enable_previous))pair_clear_toggle<=!pair_clear_toggle;
        end
    end
    stream_cdc_snapshot #(.WIDTH(3)) pair_config_i(.src_clk(clk_eth),
        .src_data({digital_loopback,pair_clear_toggle,armed&&rx_enable}),.dest_clk(adc_capture_clk),.dest_data(pair_config));
    always @(posedge adc_capture_clk)begin
        if(!adc_axis_resetn)pair_clear_seen<=0;else pair_clear_seen<=pair_config[1];
    end
    stream_iq_pair adc_pair_i(.clk(adc_capture_clk),.rst(!adc_axis_resetn),
        .enable(pair_config[0]&&!pair_config[2]),.clear(pair_config[1]!=pair_clear_seen),
        .i_data(m30_axis_tdata),.q_data(m31_axis_tdata),.i_valid(m30_axis_tvalid),.q_valid(m31_axis_tvalid),
        .m_data(adc_data),.m_valid(adc_paired_valid),.fault(adc_pair_fault),.errors(adc_pair_errors_adc));
    stream_cdc_snapshot #(.WIDTH(33)) pair_status_i(.src_clk(adc_capture_clk),
        .src_data({adc_pair_fault,adc_pair_errors_adc}),.dest_clk(clk_eth),.dest_data({adc_pair_fault_sync,adc_pair_errors}));
    wire endpoint_stop_request;
    assign adc_pair_fault_eth=rx_enable&&adc_pair_fault_sync;
    assign stop_request=endpoint_stop_request||rx_link_loss||(adc_pair_fault_eth&&!digital_loopback);
    assign s30_axis_tdata=dac_data;assign s30_axis_tvalid=dac_valid;assign dac_ready=s30_axis_tready;
    assign led={halted||axi_error_cnt!=0,calibrated_eth&&ps_status[0]};
    assign s00_axis_tdata=256'd0;assign s00_axis_tvalid=1'b1;
    assign s10_axis_tdata=256'd0;assign s10_axis_tvalid=1'b1;
    assign s20_axis_tdata=256'd0;assign s20_axis_tvalid=1'b1;
    assign m00_axis_tready=1'b1;
    assign m01_axis_tready=1'b1;
    assign m10_axis_tready=1'b1;
    assign m11_axis_tready=1'b1;
    assign m20_axis_tready=1'b1;
    assign m21_axis_tready=1'b1;
    assign m30_axis_tready=1'b1;
    assign m31_axis_tready=1'b1;
    system_wrapper  ps_rf_i(
        .adc1_clk_clk_n(adc1_clk_clk_n),
        .adc1_clk_clk_p(adc1_clk_clk_p),
        .adc_axis_resetn(adc_axis_resetn),
        .adc_capture_clk(adc_capture_clk),
        .dac2_clk_clk_n(dac2_clk_clk_n),
        .dac2_clk_clk_p(dac2_clk_clk_p),
        .data_clk(data_clk),
        .fclk_100m(fclk_100m),
        .host_resetn(host_resetn),
        .m00_axis_tdata(m00_axis_tdata),
        .m00_axis_tready(m00_axis_tready),
        .m00_axis_tvalid(m00_axis_tvalid),
        .m01_axis_tdata(m01_axis_tdata),
        .m01_axis_tready(m01_axis_tready),
        .m01_axis_tvalid(m01_axis_tvalid),
        .m10_axis_tdata(m10_axis_tdata),
        .m10_axis_tready(m10_axis_tready),
        .m10_axis_tvalid(m10_axis_tvalid),
        .m11_axis_tdata(m11_axis_tdata),
        .m11_axis_tready(m11_axis_tready),
        .m11_axis_tvalid(m11_axis_tvalid),
        .m20_axis_tdata(m20_axis_tdata),
        .m20_axis_tready(m20_axis_tready),
        .m20_axis_tvalid(m20_axis_tvalid),
        .m21_axis_tdata(m21_axis_tdata),
        .m21_axis_tready(m21_axis_tready),
        .m21_axis_tvalid(m21_axis_tvalid),
        .m30_axis_tdata(m30_axis_tdata),
        .m30_axis_tready(m30_axis_tready),
        .m30_axis_tvalid(m30_axis_tvalid),
        .m31_axis_tdata(m31_axis_tdata),
        .m31_axis_tready(m31_axis_tready),
        .m31_axis_tvalid(m31_axis_tvalid),
        .pl_resetn0(pl_resetn0),
        .rf_resetn(rf_resetn),
        .s00_axis_tdata(s00_axis_tdata),
        .s00_axis_tready(s00_axis_tready),
        .s00_axis_tvalid(s00_axis_tvalid),
        .s10_axis_tdata(s10_axis_tdata),
        .s10_axis_tready(s10_axis_tready),
        .s10_axis_tvalid(s10_axis_tvalid),
        .s20_axis_tdata(s20_axis_tdata),
        .s20_axis_tready(s20_axis_tready),
        .s20_axis_tvalid(s20_axis_tvalid),
        .s30_axis_tdata(s30_axis_tdata),
        .s30_axis_tready(s30_axis_tready),
        .s30_axis_tvalid(s30_axis_tvalid),
        .sysref_in_diff_n(sysref_in_diff_n),
        .sysref_in_diff_p(sysref_in_diff_p),
        .up_rack(up_rack),
        .up_raddr(up_raddr),
        .up_rdata(up_rdata),
        .up_rreq(up_rreq),
        .up_wack(up_wack),
        .up_waddr(up_waddr),
        .up_wdata(up_wdata),
        .up_wreq(up_wreq),
        .user_sysref_adc_0(user_sysref_adc_0),
        .user_sysref_dac_0(user_sysref_dac_0),
        .vin0_01_v_n(vin0_01_v_n),
        .vin0_01_v_p(vin0_01_v_p),
        .vin0_23_v_n(vin0_23_v_n),
        .vin0_23_v_p(vin0_23_v_p),
        .vin1_01_v_n(vin1_01_v_n),
        .vin1_01_v_p(vin1_01_v_p),
        .vin1_23_v_n(vin1_23_v_n),
        .vin1_23_v_p(vin1_23_v_p),
        .vin2_01_v_n(vin2_01_v_n),
        .vin2_01_v_p(vin2_01_v_p),
        .vin2_23_v_n(vin2_23_v_n),
        .vin2_23_v_p(vin2_23_v_p),
        .vin3_01_v_n(vin3_01_v_n),
        .vin3_01_v_p(vin3_01_v_p),
        .vin3_23_v_n(vin3_23_v_n),
        .vin3_23_v_p(vin3_23_v_p),
        .vout00_v_n(vout00_v_n),
        .vout00_v_p(vout00_v_p),
        .vout02_v_n(vout02_v_n),
        .vout02_v_p(vout02_v_p),
        .vout10_v_n(vout10_v_n),
        .vout10_v_p(vout10_v_p),
        .vout12_v_n(vout12_v_n),
        .vout12_v_p(vout12_v_p),
        .vout20_v_n(vout20_v_n),
        .vout20_v_p(vout20_v_p),
        .vout22_v_n(vout22_v_n),
        .vout22_v_p(vout22_v_p),
        .vout30_v_n(vout30_v_n),
        .vout30_v_p(vout30_v_p),
        .vout32_v_n(vout32_v_n),
        .vout32_v_p(vout32_v_p)
    );
    wire dci_locked,dci_locked_ref;
    reg ddr_sys_rst=1'b1;
    DCIRESET dci_reset_i(.RST(power_on_reset),.LOCKED(dci_locked));
    xpm_cdc_single #(.DEST_SYNC_FF(3),.SRC_INPUT_REG(0)) dci_lock_cdc_i(
        .src_clk(1'b0),.src_in(dci_locked),.dest_clk(reference_clock),.dest_out(dci_locked_ref));
    always @(posedge reference_clock)ddr_sys_rst<=power_on_reset||!dci_locked_ref;
    pl_ddr4 memory_i(
        .c0_init_calib_complete(c0_init_calib_complete),
        .dbg_clk(),
        .c0_sys_clk_p(c0_sys_clk_p),
        .c0_sys_clk_n(c0_sys_clk_n),
        .dbg_bus(),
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
        .sys_rst(ddr_sys_rst)
    );
    user_control_v22  ps_registers_i(
        .mb_busy(mb_busy_ps),
        .mb_req_cmd(mb_req_cmd_ps),
        .mb_req_arg0(mb_req_arg0_ps),
        .mb_req_arg1(mb_req_arg1_ps),
        .mb_alive(mb_alive),
        .mb_commit(mb_commit_ps),
        .mb_resp0(mb_resp0_ps),
        .mb_resp1(mb_resp1_ps),
        .axi_gp_clk(fclk_100m),
        .axi_rst(!host_resetn),
        .up_wreq(up_wreq),
        .up_waddr(up_waddr),
        .up_wdata(up_wdata),
        .up_wack(up_wack),
        .up_rreq(up_rreq),
        .up_raddr(up_raddr),
        .up_rdata(up_rdata),
        .up_rack(up_rack),
        .mtime_start(),
        .pps_select(),
        .clock_1pps(),
        .phase(),
        .rf_mode(),
        .config_done(config_done),
        .adc_freeze(),
        .adc_clear_ov(),
        .sdr_info(32'h47535431),
        .fw_ver(32'hD4B42026),
        .adc_over_volt(8'd0),
        .dev_clk_locked(rf_resetn)
    );
    stream_control  control_i(
        .s_awaddr(s_awaddr),
        .s_awvalid(s_awvalid),
        .s_awready(s_awready),
        .s_wdata(s_wdata),
        .s_wstrb(s_wstrb),
        .s_wvalid(s_wvalid),
        .s_wready(s_wready),
        .s_bresp(s_bresp),
        .s_bvalid(s_bvalid),
        .s_bready(s_bready),
        .s_araddr(s_araddr),
        .s_arvalid(s_arvalid),
        .s_arready(s_arready),
        .s_rdata(s_rdata),
        .s_rresp(s_rresp),
        .s_rvalid(s_rvalid),
        .s_rready(s_rready),
        .halted(halted),
        .underflow_cnt(underflow_cnt),
        .overflow_cnt(overflow_cnt),
        .seq_err_cnt(seq_err_cnt),
        .axi_error_cnt(axi_error_cnt),
        .level_bytes(level_bytes),
        .free_bytes(free_bytes),
        .consumed_samples(consumed_samples),
        .adc_pair_errors(adc_pair_errors),
        .enable(enable),
        .digital_loopback(digital_loopback),
        .stop_on_gap(stop_on_gap),
        .rate_mode(rate_mode),
        .start_watermark(start_watermark),
        .static_arp_enable(static_arp_enable),
        .static_peer_ip(static_peer_ip),
        .static_peer_mac(static_peer_mac),
        .wide_mode(wide_mode),
        .credit_interval(credit_interval),
        .credit_packets(credit_packets),
        .credit_low_watermark(credit_low_watermark),
        .credit_high_watermark(credit_high_watermark),
        .wide_rx_malformed_cnt(wide_rx_malformed_cnt),
        .endpoint_malformed_cnt(endpoint_malformed_cnt),
        .ingress_malformed_cnt(ingress_malformed_cnt),
        .mac_rx_overflow_cnt(mac_rx_overflow_cnt),
        .tx_enable(tx_enable),
        .rx_enable(rx_enable),
        .bist_enable(bist_enable),
        .bist_clear(bist_clear),
        .bist_busy(bist_busy),
        .bist_mode(bist_mode),
        .bist_written_bytes(bist_written_bytes),
        .bist_read_bytes(bist_read_bytes),
        .bist_cycles(bist_cycles),
        .bist_window_written(bist_window_written),
        .bist_window_read(bist_window_read),
        .bist_compare_errors(bist_compare_errors),
        .bist_axi_errors(bist_axi_errors),
        .clear_stream(clear_stream),
        .mb_busy(mb_busy),
        .mb_req_cmd(mb_req_cmd),
        .mb_req_arg0(mb_req_arg0),
        .mb_req_arg1(mb_req_arg1),
        .mb_commit(mb_commit),
        .mb_resp0(mb_resp0),
        .mb_resp1(mb_resp1),
        .clk(clk_eth),
        .rst(rst_eth),
        .ps_ready(ps_status[0]),
        .mb_alive(ps_status[1]),
        .calibrated(calibrated_eth),
        .running(busy)
    );
    reg bist_selected=0;
    wire [30:0] f_awaddr,b_awaddr;
    assign c0_ddr4_s_axi_awaddr=bist_selected?b_awaddr:f_awaddr;
    wire [7:0] f_awlen,b_awlen;
    assign c0_ddr4_s_axi_awlen=bist_selected?b_awlen:f_awlen;
    wire [2:0] f_awsize,b_awsize;
    assign c0_ddr4_s_axi_awsize=bist_selected?b_awsize:f_awsize;
    wire [1:0] f_awburst,b_awburst;
    assign c0_ddr4_s_axi_awburst=bist_selected?b_awburst:f_awburst;
    wire  f_awvalid,b_awvalid;
    assign c0_ddr4_s_axi_awvalid=bist_selected?b_awvalid:f_awvalid;
    wire  f_awready,b_awready;
    assign f_awready=!bist_selected&&c0_ddr4_s_axi_awready;
    assign b_awready=bist_selected&&c0_ddr4_s_axi_awready;
    wire [255:0] f_wdata,b_wdata;
    assign c0_ddr4_s_axi_wdata=bist_selected?b_wdata:f_wdata;
    wire [31:0] f_wstrb,b_wstrb;
    assign c0_ddr4_s_axi_wstrb=bist_selected?b_wstrb:f_wstrb;
    wire  f_wlast,b_wlast;
    assign c0_ddr4_s_axi_wlast=bist_selected?b_wlast:f_wlast;
    wire  f_wvalid,b_wvalid;
    assign c0_ddr4_s_axi_wvalid=bist_selected?b_wvalid:f_wvalid;
    wire  f_wready,b_wready;
    assign f_wready=!bist_selected&&c0_ddr4_s_axi_wready;
    assign b_wready=bist_selected&&c0_ddr4_s_axi_wready;
    wire [1:0] f_bresp,b_bresp;
    assign f_bresp=c0_ddr4_s_axi_bresp;
    assign b_bresp=c0_ddr4_s_axi_bresp;
    wire  f_bvalid,b_bvalid;
    assign f_bvalid=!bist_selected&&c0_ddr4_s_axi_bvalid;
    assign b_bvalid=bist_selected&&c0_ddr4_s_axi_bvalid;
    wire  f_bready,b_bready;
    assign c0_ddr4_s_axi_bready=bist_selected?b_bready:f_bready;
    wire [30:0] f_araddr,b_araddr;
    assign c0_ddr4_s_axi_araddr=bist_selected?b_araddr:f_araddr;
    wire [7:0] f_arlen,b_arlen;
    assign c0_ddr4_s_axi_arlen=bist_selected?b_arlen:f_arlen;
    wire [2:0] f_arsize,b_arsize;
    assign c0_ddr4_s_axi_arsize=bist_selected?b_arsize:f_arsize;
    wire [1:0] f_arburst,b_arburst;
    assign c0_ddr4_s_axi_arburst=bist_selected?b_arburst:f_arburst;
    wire  f_arvalid,b_arvalid;
    assign c0_ddr4_s_axi_arvalid=bist_selected?b_arvalid:f_arvalid;
    wire  f_arready,b_arready;
    assign f_arready=!bist_selected&&c0_ddr4_s_axi_arready;
    assign b_arready=bist_selected&&c0_ddr4_s_axi_arready;
    wire [255:0] f_rdata,b_rdata;
    assign f_rdata=c0_ddr4_s_axi_rdata;
    assign b_rdata=c0_ddr4_s_axi_rdata;
    wire [1:0] f_rresp,b_rresp;
    assign f_rresp=c0_ddr4_s_axi_rresp;
    assign b_rresp=c0_ddr4_s_axi_rresp;
    wire  f_rlast,b_rlast;
    assign f_rlast=c0_ddr4_s_axi_rlast;
    assign b_rlast=c0_ddr4_s_axi_rlast;
    wire  f_rvalid,b_rvalid;
    assign f_rvalid=!bist_selected&&c0_ddr4_s_axi_rvalid;
    assign b_rvalid=bist_selected&&c0_ddr4_s_axi_rvalid;
    wire  f_rready,b_rready;
    assign c0_ddr4_s_axi_rready=bist_selected?b_rready:f_rready;
    wire fabric_ddr_idle,bist_idle;
    reg bist_clear_toggle=0,bist_clear_seen=0;
    wire [3:0] bist_config;
    always @(posedge clk_eth)begin
        if(rst_eth)bist_clear_toggle<=0;
        else if(bist_clear)bist_clear_toggle<=!bist_clear_toggle;
    end
    stream_cdc_snapshot #(.WIDTH(4)) bist_config_i(.src_clk(clk_eth),
        .src_data({bist_clear_toggle,bist_mode,bist_enable}),.dest_clk(c0_ddr4_ui_clk),.dest_data(bist_config));
    wire bist_do_clear=bist_config[3]!=bist_clear_seen&&bist_idle&&!bist_config[0];
    always @(posedge c0_ddr4_ui_clk)begin
        if(c0_ddr4_ui_clk_sync_rst)begin bist_selected<=0;bist_clear_seen<=0;end
        else begin
            if(!bist_selected&&bist_config[0]&&fabric_ddr_idle)bist_selected<=1;
            else if(bist_selected&&!bist_config[0]&&bist_idle)bist_selected<=0;
            if(bist_do_clear)bist_clear_seen<=bist_config[3];
        end
    end
    wire [63:0] bist_written_ddr,bist_read_ddr,bist_cycles_ddr,bist_window_written_ddr,bist_window_read_ddr;
    wire [31:0] bist_compare_ddr,bist_axi_ddr;
    stream_cdc_snapshot #(.WIDTH(385)) bist_status_i(.src_clk(c0_ddr4_ui_clk),
        .src_data({bist_selected||!bist_idle,bist_axi_ddr,bist_compare_ddr,bist_window_read_ddr,
            bist_window_written_ddr,bist_cycles_ddr,bist_read_ddr,bist_written_ddr}),.dest_clk(clk_eth),
        .dest_data({bist_busy,bist_axi_errors,bist_compare_errors,bist_window_read,
            bist_window_written,bist_cycles,bist_read_bytes,bist_written_bytes}));
    stream_ddr_bist  bist_i(
        .clk(c0_ddr4_ui_clk),
        .rst(c0_ddr4_ui_clk_sync_rst),
        .enable(bist_selected&&bist_config[0]),
        .clear(bist_do_clear),
        .mode(bist_config[2:1]),
        .calibrated(c0_init_calib_complete),
        .idle(bist_idle),
        .written_bytes(bist_written_ddr),
        .read_bytes(bist_read_ddr),
        .cycles(bist_cycles_ddr),
        .window_written_bytes(bist_window_written_ddr),
        .window_read_bytes(bist_window_read_ddr),
        .compare_errors(bist_compare_ddr),
        .axi_errors(bist_axi_ddr),
        .axi_awaddr(b_awaddr),
        .axi_awlen(b_awlen),
        .axi_awsize(b_awsize),
        .axi_awburst(b_awburst),
        .axi_awvalid(b_awvalid),
        .axi_awready(b_awready),
        .axi_wdata(b_wdata),
        .axi_wstrb(b_wstrb),
        .axi_wlast(b_wlast),
        .axi_wvalid(b_wvalid),
        .axi_wready(b_wready),
        .axi_bresp(b_bresp),
        .axi_bvalid(b_bvalid),
        .axi_bready(b_bready),
        .axi_araddr(b_araddr),
        .axi_arlen(b_arlen),
        .axi_arsize(b_arsize),
        .axi_arburst(b_arburst),
        .axi_arvalid(b_arvalid),
        .axi_arready(b_arready),
        .axi_rdata(b_rdata),
        .axi_rresp(b_rresp),
        .axi_rlast(b_rlast),
        .axi_rvalid(b_rvalid),
        .axi_rready(b_rready)
    );
    wire [255:0] ep_to_fab_data;wire [31:0] ep_to_fab_keep;
    wire ep_to_fab_valid,ep_to_fab_ready,ep_to_fab_last;
    stream_axis_skid #(.DATA_WIDTH(256),.KEEP_WIDTH(32),.USER_WIDTH(1)) ep_tx_skid_i(
        .clk(clk_eth),.rst(rst_eth||clear_stream),
        .s_data(stream_tx_data),.s_keep(stream_tx_keep),.s_valid(stream_tx_valid),
        .s_ready(stream_tx_ready),.s_last(stream_tx_last),.s_user(1'b0),
        .m_data(ep_to_fab_data),.m_keep(ep_to_fab_keep),.m_valid(ep_to_fab_valid),
        .m_ready(ep_to_fab_ready),.m_last(ep_to_fab_last),.m_user());
    stream_fabric  fabric_i(
        .enable(enable),
        .clear_stream(clear_stream),
        .stop_request(stop_request),
        .tx_enable(tx_enable),
        .rx_enable(rx_enable),
        .digital_loopback(digital_loopback),
        .stop_on_gap(stop_on_gap),
        .rate_mode(rate_mode),
        .start_watermark(start_watermark),
        .dac_data(dac_data),
        .dac_valid(dac_valid),
        .dac_ready(dac_ready),
        .adc_data(adc_data),
        .running(running),
        .halted(halted),
        .armed(armed),
        .busy(busy),
        .underflow_cnt(underflow_cnt),
        .overflow_cnt(overflow_cnt),
        .seq_err_cnt(seq_err_cnt),
        .axi_error_cnt(axi_error_cnt),
        .level_bytes(level_bytes),
        .free_bytes(free_bytes),
        .consumed_samples(consumed_samples),
        .session_active(session_active),
        .eth_clk(clk_eth),
        .eth_rst(rst_eth),
        .ddr_clk(c0_ddr4_ui_clk),
        .ddr_rst(c0_ddr4_ui_clk_sync_rst),
        .net_tx_idle(endpoint_tx_idle),
        .dac_clk(data_clk),
        .adc_clk(adc_capture_clk),
        .rf_rst(!rf_resetn),
        .adc_rst(!adc_axis_resetn),
        .calibrated(c0_init_calib_complete),
        .adc_valid(adc_paired_valid),
        .ddr_idle(fabric_ddr_idle),
        .malformed_cnt(ingress_malformed_cnt),
        .tx_data(ep_to_fab_data),
        .tx_keep(ep_to_fab_keep),
        .tx_valid(ep_to_fab_valid),
        .tx_ready(ep_to_fab_ready),
        .tx_last(ep_to_fab_last),
        .rx_data(stream_rx_data),
        .rx_keep(stream_rx_keep),
        .rx_valid(stream_rx_valid),
        .rx_ready(stream_rx_ready),
        .rx_last(stream_rx_last),
        .axi_awaddr(f_awaddr),
        .axi_awlen(f_awlen),
        .axi_awsize(f_awsize),
        .axi_awburst(f_awburst),
        .axi_awvalid(f_awvalid),
        .axi_awready(f_awready),
        .axi_wdata(f_wdata),
        .axi_wstrb(f_wstrb),
        .axi_wlast(f_wlast),
        .axi_wvalid(f_wvalid),
        .axi_wready(f_wready),
        .axi_bresp(f_bresp),
        .axi_bvalid(f_bvalid),
        .axi_bready(f_bready),
        .axi_araddr(f_araddr),
        .axi_arlen(f_arlen),
        .axi_arsize(f_arsize),
        .axi_arburst(f_arburst),
        .axi_arvalid(f_arvalid),
        .axi_arready(f_arready),
        .axi_rdata(f_rdata),
        .axi_rresp(f_rresp),
        .axi_rlast(f_rlast),
        .axi_rvalid(f_rvalid),
        .axi_rready(f_rready)
    );
    wire  rx_hdr_valid;
    wire  rx_hdr_ready;
    wire [31:0] rx_src_ip;
    wire [15:0] rx_src_port;
    wire [15:0] rx_length;
    wire [63:0] rx_payload_tdata;
    wire [7:0] rx_payload_tkeep;
    wire  rx_payload_tvalid;
    wire  rx_payload_tready;
    wire  rx_payload_tlast;
    wire  rx_payload_tuser;
    wire  tx_hdr_valid;
    wire  tx_hdr_ready;
    wire [31:0] tx_dst_ip;
    wire [15:0] tx_dst_port;
    wire [15:0] tx_length;
    wire [63:0] tx_payload_tdata;
    wire [7:0] tx_payload_tkeep;
    wire  tx_payload_tvalid;
    wire  tx_payload_tready;
    wire  tx_payload_tlast;
    wire  tx_payload_tuser;
    wire  bulk_rx_hdr_valid;
    wire  bulk_rx_hdr_ready;
    wire [31:0] bulk_rx_src_ip;
    wire [15:0] bulk_rx_src_port;
    wire [15:0] bulk_rx_length;
    wire [63:0] bulk_rx_payload_tdata;
    wire [7:0] bulk_rx_payload_tkeep;
    wire  bulk_rx_payload_tvalid;
    wire  bulk_rx_payload_tready;
    wire  bulk_rx_payload_tlast;
    wire  bulk_rx_payload_tuser;
    wire  bulk_tx_hdr_valid;
    wire  bulk_tx_hdr_ready;
    wire [31:0] bulk_tx_dst_ip;
    wire [15:0] bulk_tx_dst_port;
    wire [15:0] bulk_tx_length;
    wire [63:0] bulk_tx_payload_tdata;
    wire [7:0] bulk_tx_payload_tkeep;
    wire  bulk_tx_payload_tvalid;
    wire  bulk_tx_payload_tready;
    wire  bulk_tx_payload_tlast;
    wire  bulk_tx_payload_tuser;
    wire  wide_rx_hdr_valid;
    wire  wide_rx_hdr_ready;
    wire [31:0] wide_rx_src_ip;
    wire [15:0] wide_rx_src_port;
    wire [15:0] wide_rx_length;
    wire [255:0] wide_rx_payload_tdata;
    wire [31:0] wide_rx_payload_tkeep;
    wire  wide_rx_payload_tvalid;
    wire  wide_rx_payload_tready;
    wire  wide_rx_payload_tlast;
    wire  wide_rx_payload_tuser;
    wire  wide_tx_hdr_valid;
    wire  wide_tx_hdr_ready;
    wire [31:0] wide_tx_dst_ip;
    wire [15:0] wide_tx_dst_port;
    wire [15:0] wide_tx_length;
    wire [255:0] wide_tx_payload_tdata;
    wire [31:0] wide_tx_payload_tkeep;
    wire  wide_tx_payload_tvalid;
    wire  wide_tx_payload_tready;
    wire  wide_tx_payload_tlast;
    wire  wide_tx_payload_tuser;
    awg_eth_core  network_i(
        .qsfp2_refclk_p(qsfp2_refclk_p),
        .qsfp2_refclk_n(qsfp2_refclk_n),
        .qsfp2_rx_p(qsfp2_rx_p),
        .qsfp2_rx_n(qsfp2_rx_n),
        .qsfp2_tx_p(qsfp2_tx_p),
        .qsfp2_tx_n(qsfp2_tx_n),
        .qsfp2_reset_n(qsfp2_reset_n),
        .qsfp2_lpmode(qsfp2_lpmode),
        .qsfp2_modsel_n(qsfp2_modsel_n),
        .static_arp_enable(static_arp_enable),
        .static_peer_ip(static_peer_ip),
        .static_peer_mac(static_peer_mac),
        .clk_eth(clk_eth),
        .rst_eth(rst_eth),
        .sys_reset(power_on_reset),
        .wide_enable(wide_mode),
        .clear_peer(!armed&&endpoint_tx_idle),
        .wide_malformed_cnt(wide_rx_malformed_cnt),
        .rx_link_loss(rx_link_loss),
        .mac_rx_overflow_cnt(mac_rx_overflow_cnt),
        .rx_hdr_valid(rx_hdr_valid),
        .rx_hdr_ready(rx_hdr_ready),
        .rx_src_ip(rx_src_ip),
        .rx_src_port(rx_src_port),
        .rx_length(rx_length),
        .rx_payload_tdata(rx_payload_tdata),
        .rx_payload_tkeep(rx_payload_tkeep),
        .rx_payload_tvalid(rx_payload_tvalid),
        .rx_payload_tready(rx_payload_tready),
        .rx_payload_tlast(rx_payload_tlast),
        .rx_payload_tuser(rx_payload_tuser),
        .tx_hdr_valid(tx_hdr_valid),
        .tx_hdr_ready(tx_hdr_ready),
        .tx_dst_ip(tx_dst_ip),
        .tx_dst_port(tx_dst_port),
        .tx_length(tx_length),
        .tx_payload_tdata(tx_payload_tdata),
        .tx_payload_tkeep(tx_payload_tkeep),
        .tx_payload_tvalid(tx_payload_tvalid),
        .tx_payload_tready(tx_payload_tready),
        .tx_payload_tlast(tx_payload_tlast),
        .tx_payload_tuser(tx_payload_tuser),
        .bulk_rx_hdr_valid(bulk_rx_hdr_valid),
        .bulk_rx_hdr_ready(bulk_rx_hdr_ready),
        .bulk_rx_src_ip(bulk_rx_src_ip),
        .bulk_rx_src_port(bulk_rx_src_port),
        .bulk_rx_length(bulk_rx_length),
        .bulk_rx_payload_tdata(bulk_rx_payload_tdata),
        .bulk_rx_payload_tkeep(bulk_rx_payload_tkeep),
        .bulk_rx_payload_tvalid(bulk_rx_payload_tvalid),
        .bulk_rx_payload_tready(bulk_rx_payload_tready),
        .bulk_rx_payload_tlast(bulk_rx_payload_tlast),
        .bulk_rx_payload_tuser(bulk_rx_payload_tuser),
        .bulk_tx_hdr_valid(bulk_tx_hdr_valid),
        .bulk_tx_hdr_ready(bulk_tx_hdr_ready),
        .bulk_tx_dst_ip(bulk_tx_dst_ip),
        .bulk_tx_dst_port(bulk_tx_dst_port),
        .bulk_tx_length(bulk_tx_length),
        .bulk_tx_payload_tdata(bulk_tx_payload_tdata),
        .bulk_tx_payload_tkeep(bulk_tx_payload_tkeep),
        .bulk_tx_payload_tvalid(bulk_tx_payload_tvalid),
        .bulk_tx_payload_tready(bulk_tx_payload_tready),
        .bulk_tx_payload_tlast(bulk_tx_payload_tlast),
        .bulk_tx_payload_tuser(bulk_tx_payload_tuser),
        .wide_rx_hdr_valid(wide_rx_hdr_valid),
        .wide_rx_hdr_ready(wide_rx_hdr_ready),
        .wide_rx_src_ip(wide_rx_src_ip),
        .wide_rx_src_port(wide_rx_src_port),
        .wide_rx_length(wide_rx_length),
        .wide_rx_payload_tdata(wide_rx_payload_tdata),
        .wide_rx_payload_tkeep(wide_rx_payload_tkeep),
        .wide_rx_payload_tvalid(wide_rx_payload_tvalid),
        .wide_rx_payload_tready(wide_rx_payload_tready),
        .wide_rx_payload_tlast(wide_rx_payload_tlast),
        .wide_rx_payload_tuser(wide_rx_payload_tuser),
        .wide_tx_hdr_valid(wide_tx_hdr_valid),
        .wide_tx_hdr_ready(wide_tx_hdr_ready),
        .wide_tx_dst_ip(wide_tx_dst_ip),
        .wide_tx_dst_port(wide_tx_dst_port),
        .wide_tx_length(wide_tx_length),
        .wide_tx_payload_tdata(wide_tx_payload_tdata),
        .wide_tx_payload_tkeep(wide_tx_payload_tkeep),
        .wide_tx_payload_tvalid(wide_tx_payload_tvalid),
        .wide_tx_payload_tready(wide_tx_payload_tready),
        .wide_tx_payload_tlast(wide_tx_payload_tlast),
        .wide_tx_payload_tuser(wide_tx_payload_tuser),
        .rx_gt_locked(),
        .rx_aligned(),
        .rx_frames(),
        .rx_udp_9100(),
        .rx_udp_9101(),
        .rx_udp_other(),
        .rx_non_ip(),
        .tx_frames()
    );
    awg_eth_bridge #(.BUILD_ID(32'hD4B42026),.MAX_WORDS(256),.RX_FIFO_DEPTH(4096),.TX_FIFO_DEPTH(4096)) control_bridge_i(
        .rx_hdr_valid(rx_hdr_valid),
        .rx_hdr_ready(rx_hdr_ready),
        .rx_src_ip(rx_src_ip),
        .rx_src_port(rx_src_port),
        .rx_length(rx_length),
        .rx_payload_tdata(rx_payload_tdata),
        .rx_payload_tkeep(rx_payload_tkeep),
        .rx_payload_tvalid(rx_payload_tvalid),
        .rx_payload_tready(rx_payload_tready),
        .rx_payload_tlast(rx_payload_tlast),
        .rx_payload_tuser(rx_payload_tuser),
        .tx_hdr_valid(tx_hdr_valid),
        .tx_hdr_ready(tx_hdr_ready),
        .tx_dst_ip(tx_dst_ip),
        .tx_dst_port(tx_dst_port),
        .tx_length(tx_length),
        .tx_payload_tdata(tx_payload_tdata),
        .tx_payload_tkeep(tx_payload_tkeep),
        .tx_payload_tvalid(tx_payload_tvalid),
        .tx_payload_tready(tx_payload_tready),
        .tx_payload_tlast(tx_payload_tlast),
        .tx_payload_tuser(tx_payload_tuser),
        .clk_eth(clk_eth),
        .rst_eth(rst_eth),
        .host_clk(clk_eth),
        .host_resetn(!rst_eth),
        .m_awaddr(s_awaddr),
        .m_awvalid(s_awvalid),
        .m_awready(s_awready),
        .m_wdata(s_wdata),
        .m_wstrb(s_wstrb),
        .m_wvalid(s_wvalid),
        .m_wready(s_wready),
        .m_bresp(s_bresp),
        .m_bvalid(s_bvalid),
        .m_bready(s_bready),
        .m_araddr(s_araddr),
        .m_arvalid(s_arvalid),
        .m_arready(s_arready),
        .m_rdata(s_rdata),
        .m_rresp(s_rresp),
        .m_rvalid(s_rvalid),
        .m_rready(s_rready)
    );
    wire [255:0] endpoint_rx_data,endpoint_tx_data,credit_data;
    wire [31:0] endpoint_rx_keep,endpoint_tx_keep,credit_keep;
    wire endpoint_rx_valid,endpoint_rx_ready,endpoint_rx_last,endpoint_rx_error;
    wire endpoint_tx_valid,endpoint_tx_ready,endpoint_tx_last,credit_valid,credit_ready,credit_last;
    wire [255:0] narrow_rx_data;wire [31:0] narrow_rx_keep;
    wire narrow_rx_valid,narrow_rx_ready,narrow_rx_last,narrow_rx_error,narrow_tx_ready;
    assign endpoint_rx_data=wide_mode?wide_rx_payload_tdata:narrow_rx_data;
    assign endpoint_rx_keep=wide_mode?wide_rx_payload_tkeep:narrow_rx_keep;
    assign endpoint_rx_valid=wide_mode?wide_rx_payload_tvalid:narrow_rx_valid;
    assign endpoint_rx_last=wide_mode?wide_rx_payload_tlast:narrow_rx_last;
    assign endpoint_rx_error=wide_mode?wide_rx_payload_tuser:narrow_rx_error;
    assign narrow_rx_ready=!wide_mode&&endpoint_rx_ready;
    assign wide_rx_payload_tready=wide_mode&&endpoint_rx_ready;
    assign wide_tx_payload_tdata=endpoint_tx_data;assign wide_tx_payload_tkeep=endpoint_tx_keep;
    assign wide_tx_payload_tvalid=wide_mode&&endpoint_tx_valid;
    assign wide_tx_payload_tlast=endpoint_tx_last;assign wide_tx_payload_tuser=0;
    assign endpoint_tx_ready=wide_mode?wide_tx_payload_tready:narrow_tx_ready;
    axis64_to_axis256  data_upsizer_i(
        .clk(clk_eth),
        .rst(rst_eth),
        .s_tdata(bulk_rx_payload_tdata),
        .s_tkeep(bulk_rx_payload_tkeep),
        .s_tvalid(bulk_rx_payload_tvalid),
        .s_tready(bulk_rx_payload_tready),
        .s_tlast(bulk_rx_payload_tlast),
        .s_tuser(bulk_rx_payload_tuser),
        .m_tdata(narrow_rx_data),
        .m_tkeep(narrow_rx_keep),
        .m_tvalid(narrow_rx_valid),
        .m_tready(narrow_rx_ready),
        .m_tlast(narrow_rx_last),
        .m_tuser(narrow_rx_error)
    );
    axis256_to_axis64  data_downsizer_i(
        .clk(clk_eth),
        .rst(rst_eth),
        .m_tdata(bulk_tx_payload_tdata),
        .m_tkeep(bulk_tx_payload_tkeep),
        .m_tvalid(bulk_tx_payload_tvalid),
        .m_tready(bulk_tx_payload_tready),
        .m_tlast(bulk_tx_payload_tlast),
        .m_tuser(bulk_tx_payload_tuser),
        .s_tdata(endpoint_tx_data),
        .s_tkeep(endpoint_tx_keep),
        .s_tlast(endpoint_tx_last),
        .s_tvalid(endpoint_tx_valid&&!wide_mode),
        .s_tready(narrow_tx_ready),
        .s_tuser(1'b0)
    );
    wire  endpoint_rx_hdr_valid;
    assign endpoint_rx_hdr_valid=wide_mode?wide_rx_hdr_valid:bulk_rx_hdr_valid;
    wire  endpoint_rx_hdr_ready;
    assign wide_rx_hdr_ready=wide_mode&&endpoint_rx_hdr_ready;
    assign bulk_rx_hdr_ready=!wide_mode&&endpoint_rx_hdr_ready;
    wire [31:0] endpoint_rx_src_ip;
    assign endpoint_rx_src_ip=wide_mode?wide_rx_src_ip:bulk_rx_src_ip;
    wire [15:0] endpoint_rx_src_port;
    assign endpoint_rx_src_port=wide_mode?wide_rx_src_port:bulk_rx_src_port;
    wire [15:0] endpoint_rx_length;
    assign endpoint_rx_length=wide_mode?wide_rx_length:bulk_rx_length;
    wire  endpoint_tx_hdr_valid;
    assign wide_tx_hdr_valid=wide_mode&&endpoint_tx_hdr_valid;
    assign bulk_tx_hdr_valid=!wide_mode&&endpoint_tx_hdr_valid;
    wire  endpoint_tx_hdr_ready;
    assign endpoint_tx_hdr_ready=wide_mode?wide_tx_hdr_ready:bulk_tx_hdr_ready;
    wire [31:0] endpoint_tx_dst_ip;
    assign wide_tx_dst_ip=endpoint_tx_dst_ip;
    assign bulk_tx_dst_ip=endpoint_tx_dst_ip;
    wire [15:0] endpoint_tx_dst_port;
    assign wide_tx_dst_port=endpoint_tx_dst_port;
    assign bulk_tx_dst_port=endpoint_tx_dst_port;
    wire [15:0] endpoint_tx_length;
    assign wide_tx_length=endpoint_tx_length;
    assign bulk_tx_length=endpoint_tx_length;
    stream_udp_endpoint  endpoint_i(
        .stop_request(endpoint_stop_request),
        .force_credit(force_credit),
        .session_active(session_active),
        .credit_data(credit_data),
        .credit_keep(credit_keep),
        .credit_valid(credit_valid),
        .credit_ready(credit_ready),
        .credit_last(credit_last),
        .clk(clk_eth),
        .rst(rst_eth),
        .arm(armed),
        .rx_data_enable(tx_enable),
        .tx_idle(endpoint_tx_idle),
        .malformed_cnt(endpoint_malformed_cnt),
        .rx_hdr_valid(endpoint_rx_hdr_valid),
        .rx_hdr_ready(endpoint_rx_hdr_ready),
        .rx_src_ip(endpoint_rx_src_ip),
        .rx_src_port(endpoint_rx_src_port),
        .rx_length(endpoint_rx_length),
        .tx_hdr_valid(endpoint_tx_hdr_valid),
        .tx_hdr_ready(endpoint_tx_hdr_ready),
        .tx_dst_ip(endpoint_tx_dst_ip),
        .tx_dst_port(endpoint_tx_dst_port),
        .tx_length(endpoint_tx_length),
        .rx_data(endpoint_rx_data),
        .rx_keep(endpoint_rx_keep),
        .rx_valid(endpoint_rx_valid),
        .rx_ready(endpoint_rx_ready),
        .rx_last(endpoint_rx_last),
        .tx_data(endpoint_tx_data),
        .tx_keep(endpoint_tx_keep),
        .tx_valid(endpoint_tx_valid),
        .tx_ready(endpoint_tx_ready),
        .tx_last(endpoint_tx_last),
        .rx_error(endpoint_rx_error),
        .rx_stream_data(stream_rx_data),
        .rx_stream_keep(stream_rx_keep),
        .rx_stream_valid(stream_rx_valid),
        .rx_stream_ready(stream_rx_ready),
        .rx_stream_last(stream_rx_last),
        .tx_stream_data(stream_tx_data),
        .tx_stream_keep(stream_tx_keep),
        .tx_stream_valid(stream_tx_valid),
        .tx_stream_ready(stream_tx_ready),
        .tx_stream_last(stream_tx_last)
    );
    stream_credit  credit_i(
        .clk(clk_eth),
        .rst(rst_eth||clear_stream),
        .enable(session_active),
        .force_update(force_credit),
        .interval_cycles(credit_interval),
        .packet_interval(credit_packets),
        .packet_event(stream_tx_valid&&stream_tx_ready&&stream_tx_last),
        .low_watermark(credit_low_watermark),
        .high_watermark(credit_high_watermark),
        .consumed_samples(consumed_samples),
        .ddr_free_bytes({32'd0,free_bytes}),
        .ddr_level_bytes({32'd0,level_bytes}),
        .underflow_cnt(underflow_cnt),
        .overflow_cnt(overflow_cnt),
        .seq_err_cnt(seq_err_cnt),
        .m_data(credit_data),
        .m_keep(credit_keep),
        .m_valid(credit_valid),
        .m_ready(credit_ready),
        .m_last(credit_last)
    );
endmodule
`default_nettype wire
