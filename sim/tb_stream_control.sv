`timescale 1ns/1ps
module tb_stream_control;
    reg clk=0;always #5 clk=~clk;
    reg rst=1,ps_ready=0,calibrated=0,running=0;
    reg [31:0] awaddr=0,wdata=0,araddr=0;
    reg [3:0] wstrb=15;
    reg awvalid=0,wvalid=0,bready=0,arvalid=0,rready=0;
    wire awready,wready,bvalid,arready,rvalid;
    wire [1:0] bresp,rresp;wire [31:0] rdata;
    wire enable,loopback,stop_on_gap,static_enable,clear_stream,mb_busy;
    wire disable_tx,disable_rx,tx_enable,rx_enable;
    wire [1:0] rate_mode;wire [31:0] watermark,peer_ip,mb_cmd,mb_arg0,mb_arg1;
    wire [47:0] peer_mac;
    wire wide_mode,bist_enable,bist_clear;wire [1:0] bist_mode;
    reg bist_busy=0;
    reg [31:0] mb_commit=0;
    reg [31:0] wide_malformed=0,endpoint_malformed=0,ingress_malformed=0,mac_overflow=0;
    reg [63:0] consumed=64'h12345678ffffffff;
    stream_control dut(
        .clk(clk),.rst(rst),.s_awaddr(awaddr),.s_awvalid(awvalid),.s_awready(awready),
        .s_wdata(wdata),.s_wstrb(wstrb),.s_wvalid(wvalid),.s_wready(wready),
        .s_bresp(bresp),.s_bvalid(bvalid),.s_bready(bready),
        .s_araddr(araddr),.s_arvalid(arvalid),.s_arready(arready),
        .s_rdata(rdata),.s_rresp(rresp),.s_rvalid(rvalid),.s_rready(rready),
        .ps_ready(ps_ready),.calibrated(calibrated),.running(running),.halted(1'b0),
        .underflow_cnt(32'd3),.overflow_cnt(32'd4),.seq_err_cnt(32'd5),.axi_error_cnt(32'd6),
        .level_bytes(32'd4096),.free_bytes(32'h7ffff000),.consumed_samples(consumed),.adc_pair_errors(32'd0),
        .enable(enable),.digital_loopback(loopback),.stop_on_gap(stop_on_gap),.rate_mode(rate_mode),
        .start_watermark(watermark),.static_arp_enable(static_enable),.static_peer_ip(peer_ip),
        .static_peer_mac(peer_mac),.clear_stream(clear_stream),.mb_busy(mb_busy),
        .disable_tx(disable_tx),.disable_rx(disable_rx),.tx_enable(tx_enable),.rx_enable(rx_enable),
        .mb_req_cmd(mb_cmd),.mb_req_arg0(mb_arg0),.mb_req_arg1(mb_arg1),
        .mb_alive(1'b1),.mb_commit(mb_commit),.mb_resp0(32'habcdef01),.mb_resp1(32'h12345678),
        .wide_rx_malformed_cnt(wide_malformed),.endpoint_malformed_cnt(endpoint_malformed),
        .ingress_malformed_cnt(ingress_malformed),.mac_rx_overflow_cnt(mac_overflow),
        .wide_mode(wide_mode),.bist_enable(bist_enable),.bist_mode(bist_mode),.bist_clear(bist_clear),
        .bist_busy(bist_busy),.bist_written_bytes(64'h1234567887654321),.bist_read_bytes(64'd2048),
        .bist_cycles(64'd100),.bist_window_written(64'd1024),.bist_window_read(64'd512),
        .bist_compare_errors(32'd7),.bist_axi_errors(32'd9));
    integer checks=0;
    task write_reg(input [31:0] address,input [31:0] value,input [3:0] mask,input integer order,input [1:0] expected);
        begin
            @(negedge clk);awaddr=address;wdata=value;wstrb=mask;
            if(order==0)begin
                awvalid=1;do @(posedge clk);while(!awready);@(negedge clk);awvalid=0;
                repeat(3)@(negedge clk);wvalid=1;do @(posedge clk);while(!wready);@(negedge clk);wvalid=0;
            end else begin
                wvalid=1;do @(posedge clk);while(!wready);@(negedge clk);wvalid=0;
                repeat(2)@(negedge clk);awvalid=1;do @(posedge clk);while(!awready);@(negedge clk);awvalid=0;
            end
            wait(bvalid);repeat(3)begin @(negedge clk);if(!bvalid||bresp!==expected)$fatal(1,"write response addr=%h got=%d expected=%d",address,bresp,expected);end
            bready=1;@(negedge clk);bready=0;checks=checks+1;
        end
    endtask
    task read_reg(input [31:0] address,input [31:0] expected);
        begin
            @(negedge clk);araddr=address;arvalid=1;
            do @(posedge clk);while(!arready);@(negedge clk);arvalid=0;
            wait(rvalid);repeat(3)begin @(negedge clk);if(!rvalid||rresp||rdata!==expected)$fatal(1,"read addr=%h got=%h expected=%h",address,rdata,expected);end
            rready=1;@(negedge clk);rready=0;checks=checks+1;
        end
    endtask
    initial begin
        repeat(5)@(negedge clk);rst=0;
        read_reg(0,32'h47535431);read_reg(4,32'h00010000);read_reg('h18,0);
        read_reg('h2c,625000);read_reg('h54,64);read_reg('h58,33554432);read_reg('h5c,134217728);
        write_reg('h2c,320000,15,0,0);read_reg('h2c,320000);
        write_reg('h54,32,15,0,0);read_reg('h54,32);
        write_reg('hc,1,15,0,2);if(enable)$fatal(1,"unready start accepted");
        ps_ready=1;calibrated=1;
        write_reg('h10,2,15,1,0);write_reg('h14,8192,15,0,0);
        write_reg('h1c,32'hc0a82a0a,15,1,0);write_reg('h20,32'h89abcdef,15,0,0);
        write_reg('h24,32'h00000247,3,1,0);write_reg('h18,1,1,0,0);
        read_reg('h24,'h247);read_reg('h14,8192);
        write_reg('h1c,32'h00000014,1,0,0);read_reg('h1c,32'hc0a82a14);
        write_reg('hc,7,1,1,0);if(!enable||!loopback||!stop_on_gap)$fatal(1,"start config");
        running=1;
        write_reg('h2c,100,15,0,2);write_reg('h54,1,15,0,2);
        write_reg('h10,0,15,0,2);write_reg('h14,16384,15,1,2);write_reg('h18,0,1,0,2);
        read_reg('h48,32'hffffffff);consumed=64'h9999999900000000;read_reg('h4c,32'h12345678);
        write_reg('h70,32'h11223344,15,1,0);write_reg('h74,32'h55667788,15,0,0);
        write_reg('h78,32'h00010003,15,1,0);
        if(!mb_busy||mb_cmd!==32'h00010003||mb_arg0!==32'h11223344||mb_arg1!==32'h55667788)$fatal(1,"mailbox request");
        write_reg('h70,0,15,0,2);
        mb_commit=32'h00020001;repeat(3)@(negedge clk);if(!mb_busy)$fatal(1,"wrong completion");
        mb_commit=32'h00010001;repeat(3)@(negedge clk);
        read_reg('h7c,32'h00010002);read_reg('h80,32'habcdef01);read_reg('h84,32'h12345678);
        repeat(20)read_reg('h7c,32'h00010002);
        write_reg('h78,32'h00010003,15,1,2);
        write_reg('hc,0,1,1,0);running=0;write_reg('h10,0,15,0,0);
        write_reg('h28,1,1,0,0);read_reg('h28,1);
        write_reg('h90,7,1,0,0);if(!bist_enable||bist_mode!=3)$fatal(1,"BIST start");
        write_reg('hc,1,1,0,2);
        bist_busy=1;write_reg('h90,0,1,0,0);
        if(bist_enable)$fatal(1,"BIST stop request");
        write_reg('hc,1,1,0,2);read_reg('h90,14);
        bist_busy=0;write_reg('h90,4,1,0,0);read_reg('h90,4);
        read_reg('ha0,32'h87654321);read_reg('ha4,32'h12345678);
        read_reg('ha8,2048);read_reg('hb0,100);read_reg('hc8,7);read_reg('hcc,9);
        wide_malformed=1;endpoint_malformed=2;ingress_malformed=3;mac_overflow=4;
        read_reg('h60,6);read_reg('h64,4);
        write_reg('hc,'h30,15,0,0);read_reg('hc,'h30);
        if(tx_enable||rx_enable||!disable_tx||!disable_rx)$fatal(1,"disable direction bits");
        write_reg('hc,0,1,0,0);write_reg('hc,1,1,0,0);if(!enable)$fatal(1,"start after BIST drained");
        $display("CONTROL_TEST_PASS checks=%0d independent_aw_w=1 wstrb=1 response_stall=1 snapshot=1 mailbox=1",checks);$finish;
    end
    initial begin #100000;$fatal(1,"control timeout");end
endmodule
