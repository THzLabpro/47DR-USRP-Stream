`timescale 1ns/1ps
`default_nettype none
module tb_stream_system_flow;
    reg clk_eth=0,c0_ddr4_ui_clk=0,data_clk=0,adc_capture_clk=0,rst_eth=1;
    always #1.6 clk_eth=~clk_eth;
    always #1.666 c0_ddr4_ui_clk=~c0_ddr4_ui_clk;
    always #8 data_clk=~data_clk;
    initial begin #3;forever #8 adc_capture_clk=~adc_capture_clk;end
    wire rf_resetn=!rst_eth,adc_axis_resetn=!rst_eth,c0_ddr4_ui_clk_sync_rst=rst_eth;
    wire calibrated_eth=!rst_eth,c0_init_calib_complete=!rst_eth;
    wire [1:0] ps_status=3;
    wire mb_busy;wire [31:0] mb_req_cmd,mb_req_arg0,mb_req_arg1;wire [31:0] mb_commit=0,mb_resp0=0,mb_resp1=0;
    wire [127:0] m30_axis_tdata={8{16'h2468}},m31_axis_tdata={8{16'h1354}};
    reg m30_axis_tvalid=1,m31_axis_tvalid=1;
    wire [17:0] f_awaddr,f_araddr;wire [7:0] f_awlen,f_arlen;
    wire [2:0] f_awsize,f_arsize;
    wire [1:0] f_awburst,f_arburst;wire [1:0] f_bresp=0,f_rresp=0;
    wire f_awvalid,f_awready,f_wvalid,f_wready,f_wlast,f_bvalid,f_bready;
    wire f_arvalid,f_arready,f_rvalid,f_rready,f_rlast,fabric_ddr_idle;
    wire [255:0] f_wdata,f_rdata;wire [31:0] f_wstrb;
    wire endpoint_rx_hdr_ready,endpoint_tx_hdr_valid;wire endpoint_tx_hdr_ready=1;
    wire [31:0] endpoint_rx_src_ip=32'h7f000001;wire [31:0] endpoint_tx_dst_ip;
    wire [15:0] endpoint_rx_src_port=9102;wire [15:0] endpoint_tx_dst_port,endpoint_tx_length;
    reg [15:0] endpoint_rx_length=0;
    reg endpoint_rx_hdr_valid=0;
    `include "stream_integration.svh"
    assign dac_ready=1;
    assign rx_link_loss=0;
    assign bist_busy=0;
    assign wide_rx_malformed_cnt=0;
    assign mac_rx_overflow_cnt=0;
    stream_test_mig #(.SHARED(1)) memory(
        .clk(c0_ddr4_ui_clk),.rst(rst_eth),.awaddr(f_awaddr),.awlen(f_awlen),.awvalid(f_awvalid),.awready(f_awready),
        .wdata(f_wdata),.wstrb(f_wstrb),.wlast(f_wlast),.wvalid(f_wvalid),.wready(f_wready),.bvalid(f_bvalid),.bready(f_bready),
        .araddr(f_araddr),.arlen(f_arlen),.arvalid(f_arvalid),.arready(f_arready),.rdata(f_rdata),
        .rlast(f_rlast),.rvalid(f_rvalid),.rready(f_rready),.corrupt(1'b0));
    reg [31:0] addr=0,value=0;reg wr=0;
    assign s_awaddr=addr;assign s_wdata=value;assign s_wstrb=15;
    assign s_awvalid=wr;assign s_wvalid=wr;assign s_bready=1;
    assign s_arvalid=0;assign s_araddr=0;assign s_rready=1;
    task automatic write_reg(input [31:0] a,v);
        @(negedge clk_eth);addr=a;value=v;wr=1;
        @(posedge clk_eth);if(!s_awready||!s_wready)$fatal(1,"AXI-Lite not ready");
        @(negedge clk_eth);wr=0;wait(s_bvalid);if(s_bresp!==0)$fatal(1,"control write %h",a);
        @(negedge clk_eth);
    endtask
    function automatic [255:0] pattern(input integer n);
        for(integer k=0;k<8;k=k+1)pattern[k*32+:32]=n*8+k+1;
    endfunction
    reg [255:0] word_in=0;reg valid=0,last=0;
    assign endpoint_rx_valid=valid;assign endpoint_rx_data=word_in;assign endpoint_rx_keep='1;
    assign endpoint_rx_last=last;assign endpoint_rx_error=0;assign endpoint_tx_ready=1;
    task automatic send_packet(input [7:0] kind,input integer pkt);
        @(negedge clk_eth);endpoint_rx_length=kind==1?8192:32;endpoint_rx_hdr_valid=1;
        do @(posedge clk_eth);while(!endpoint_rx_hdr_ready);
        @(negedge clk_eth);endpoint_rx_hdr_valid=0;
        for(integer i=0;i<=(kind==1?255:0);i=i+1)begin
            word_in=i?pattern(pkt*255+i-1):{64'd1,64'(pkt*2040),64'(pkt),16'(kind==1?2040:0),16'd0,kind,24'h014753};
            valid=1;last=kind!=1||i==255;
            do @(posedge clk_eth);while(!endpoint_rx_ready);
            @(negedge clk_eth);
        end
        valid=0;last=0;
    endtask

    integer packets=0,credits=0,beat=0,played=0,replies=0;
    reg [63:0] ack=0;reg [15:0] length=0;
    reg monitoring=0;
    always @(posedge data_clk)if(monitoring)begin
        if(dac_valid)begin
            if(!tx_enable||dac_data!==pattern(played))$fatal(1,"DAC mismatch beat=%0d",played);
            played<=played+1;
        end else if(played!=0&&running)$fatal(1,"DAC gap after beat %0d",played);
    end
    always @(posedge clk_eth)if(!rst_eth)begin
        if(monitoring&&(overflow_cnt||underflow_cnt||seq_err_cnt||axi_error_cnt||ingress_malformed_cnt))
            $fatal(1,"stream errors U/O/S/AXI=%0d/%0d/%0d/%0d",underflow_cnt,overflow_cnt,seq_err_cnt,axi_error_cnt);
        if(armed&&!tx_enable&&(ep_to_fab_valid||stream_tx_valid||f_awvalid||f_arvalid))$fatal(1,"stray TX admitted");
        if(endpoint_tx_hdr_valid)begin
            if(length||endpoint_tx_dst_ip!==endpoint_rx_src_ip||endpoint_tx_dst_port!==9102||
               (endpoint_tx_length!=48&&endpoint_tx_length!=8192))$fatal(1,"reply metadata");
            length<=endpoint_tx_length;
        end
        if(endpoint_tx_valid)begin
            if(!length||endpoint_tx_keep!==((length==48&&beat==1)?32'hffff:32'hffffffff)||
               endpoint_tx_last!==(length==48?beat==1:beat==255))$fatal(1,"reply framing");
            if(length==48)begin
                if(beat==0)begin
                    if(endpoint_tx_data[31:0]!==32'h03014753||endpoint_tx_data[127:64]<ack||
                        endpoint_tx_data[191:128]+endpoint_tx_data[255:192]!=262144)$fatal(1,"credit contents");
                    ack<=endpoint_tx_data[127:64];
                end else begin
                    if(endpoint_tx_data[95:0]!==0||endpoint_tx_data[127:96]!==credits+1)$fatal(1,"credit errors");
                    credits<=credits+1;
                end
            end else begin
                if(!rx_enable)$fatal(1,"TX-only returned RX data");
                if(beat==0)begin
                    if(endpoint_tx_data!=={64'd1,64'(packets*2040),64'(packets),16'd2040,16'd0,32'h02014753})
                        $fatal(1,"RX sequence %0d",packets);
                end else if(endpoint_tx_data!==(digital_loopback?pattern(packets*255+beat-1):{8{32'h13542468}}))
                    $fatal(1,"RX mismatch packet=%0d beat=%0d",packets,beat);
                if(endpoint_tx_last)packets<=packets+1;
            end
            if(endpoint_tx_last)begin length<=0;beat<=0;replies<=replies+1;end else beat<=beat+1;
        end
    end
    task automatic start_case(input [31:0] flags);
        rst_eth=1;repeat(60)@(negedge clk_eth);
        packets=0;credits=0;played=0;ack=0;replies=0;m31_axis_tvalid=!flags[5];rst_eth=0;
        // Allow the power-on XPM reset to finish before the first host command.
        wait(!busy);repeat(256)@(negedge clk_eth);write_reg('h14,32768);write_reg('h2c,4096);write_reg('hc,flags|1);
        wait(armed);repeat(128)@(negedge clk_eth);monitoring=1;
        if(flags[4])begin
            repeat(180000)begin
                @(negedge clk_eth);
                if(running||session_active||fabric_i.source_samples!==0||overflow_cnt!==0||replies)
                    $fatal(1,"RX started before HELLO");
            end
        end
        send_packet(4,0);wait(credits>0);
        if(!session_active)$fatal(1,"HELLO");
    endtask
    task automatic stop_case;
        send_packet(5,0);wait(!busy);repeat(80)@(negedge clk_eth);
        if(armed||running||session_active||!halted||!endpoint_tx_idle||!fabric_ddr_idle||length||beat)
            $fatal(1,"STOP did not drain");
        monitoring=0;
    endtask
    task automatic long_tx(input bit duplex);
        start_case(duplex?2:32);
        if(!duplex)begin
            if(adc_pair_fault||adc_pair_errors||adc_pair_i.enable)$fatal(1,"ADC pair enabled");
            force adc_pair_fault_sync=1;repeat(16)@(negedge clk_eth);
            if(stop_request||!armed||halted)$fatal(1,"disabled ADC stopped TX");
            release adc_pair_fault_sync;
        end
        for(integer p=0;p<224;p=p+1)begin
            wait((p+1)*2040<=ack+49152);
            send_packet(1,p);
        end
        // Keep four packets of tail data so STOP is issued before intentional starvation.
        wait(played>=220*255);if(duplex)wait(packets>=220);
        if(ack<200*2040||endpoint_malformed_cnt||!running)$fatal(1,"long stream accounting");
        stop_case();
        $display("LONG_FLOW duplex=%0d sent=224 DAC_beats=%0d rx_packets=%0d credits=%0d U/O/S=0",duplex,played,packets,credits);
    endtask
    initial begin
        start_case(16);wait(packets==3);send_packet(1,0);wait(packets>=16);
        if(endpoint_malformed_cnt!==1||!running||credits<2)$fatal(1,"RX-only stray data");
        stop_case();
        $display("RX_ONLY pre_HELLO_us=576 rx_packets=%0d stray_rejected=1 credits=%0d overflow=0",packets,credits);
        long_tx(0);long_tx(1);
        $display("SYSTEM_FLOW_TEST_PASS");$finish;
    end
    initial begin #5000000;$fatal(1,"flow timeout played=%0d packets=%0d ack=%0d state=%0d",played,packets,ack,fabric_i.state);end
endmodule
`default_nettype wire
