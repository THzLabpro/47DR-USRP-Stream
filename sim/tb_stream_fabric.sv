`timescale 1ns/1ps
module tb_stream_fabric;
    reg eth=0,ddr=0,dac=0,adc=0,rst=1,enable=0;
    always #1.6 eth=~eth;
    always #1.666667 ddr=~ddr;
    always #8 dac=~dac;
    initial begin #3;forever #8 adc=~adc;end
    reg [255:0] tx_data=0;reg tx_valid=0,tx_last=0;wire tx_ready;
    wire [255:0] rx_data,dac_data;wire [31:0] rx_keep;wire rx_valid,rx_last,dac_valid;
    reg rx_ready=0;wire dac_ready;
    wire running,halted,armed,busy;wire [31:0] underflows,overflows,seq_errors,axi_errors,level,free_bytes;
    wire [63:0] consumed;
    wire [12:0] awaddr,araddr;wire [7:0] awlen,arlen;wire [2:0] awsize,arsize;
    wire [1:0] awburst,arburst;wire awvalid,awready,wvalid,wready,wlast,bready;
    wire [255:0] wdata;wire [31:0] wstrb;reg bvalid=0;
    wire arvalid,arready,rready;reg rvalid=0,rlast=0;reg [255:0] rdata;
    stream_fabric #(.ADDR_WIDTH(13),.RX_SLOTS(4)) dut(
        .eth_clk(eth),.eth_rst(rst),.ddr_clk(ddr),.ddr_rst(rst),.dac_clk(dac),.adc_clk(adc),.rf_rst(rst),.adc_rst(rst),
        .calibrated(!rst),.enable(enable),.clear_stream(1'b0),.stop_request(1'b0),
        .digital_loopback(1'b1),.stop_on_gap(1'b0),.rate_mode(2'd0),.start_watermark(32'd4096),
        .tx_data(tx_data),.tx_keep(32'hffffffff),.tx_valid(tx_valid),.tx_ready(tx_ready),.tx_last(tx_last),
        .rx_data(rx_data),.rx_keep(rx_keep),.rx_valid(rx_valid),.rx_ready(rx_ready),.rx_last(rx_last),
        .dac_data(dac_data),.dac_valid(dac_valid),.dac_ready(dac_ready),.adc_data(256'd0),.adc_valid(1'b0),
        .running(running),.halted(halted),.armed(armed),.busy(busy),.underflow_cnt(underflows),
        .overflow_cnt(overflows),.seq_err_cnt(seq_errors),.axi_error_cnt(axi_errors),
        .level_bytes(level),.free_bytes(free_bytes),.consumed_samples(consumed),
        .axi_awaddr(awaddr),.axi_awlen(awlen),.axi_awsize(awsize),.axi_awburst(awburst),
        .axi_awvalid(awvalid),.axi_awready(awready),.axi_wdata(wdata),.axi_wstrb(wstrb),
        .axi_wlast(wlast),.axi_wvalid(wvalid),.axi_wready(wready),.axi_bresp(2'd0),
        .axi_bvalid(bvalid),.axi_bready(bready),.axi_araddr(araddr),.axi_arlen(arlen),
        .axi_arsize(arsize),.axi_arburst(arburst),.axi_arvalid(arvalid),.axi_arready(arready),
        .axi_rdata(rdata),.axi_rresp(2'd0),.axi_rlast(rlast),.axi_rvalid(rvalid),.axi_rready(rready));
    reg [255:0] memory[0:255];reg [31:0] random_state=32'h47532026;
    reg wactive=0,ractive=0;integer wptr=0,rptr=0,wleft=0,rleft=0;
    integer written=0,read_beats=0,bursts=0;
    assign awready=!wactive&&!bvalid&&random_state[0];
    assign wready=wactive&&random_state[1];
    assign arready=!ractive&&!rvalid&&random_state[2];
    always @(posedge ddr)begin
        random_state<={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        if(!rst)begin
            if(awvalid&&awready)begin
                if(awaddr[4:0]!=0||awsize!=5||awburst!=1||awaddr+(awlen+1)*32>8192)$fatal(1,"bad AW burst");
                wactive<=1;wptr<=awaddr/32;wleft<=awlen+1;bursts<=bursts+1;
            end
            if(wvalid&&wready)begin
                if(wstrb!=32'hffffffff||wlast!=(wleft==1))$fatal(1,"bad W burst");
                memory[wptr]<=wdata;wptr<=wptr+1;wleft<=wleft-1;written<=written+1;
                if(wlast)begin wactive<=0;bvalid<=1;end
            end
            if(bvalid&&bready)bvalid<=0;
            if(arvalid&&arready)begin
                if(araddr[4:0]!=0||arsize!=5||arburst!=1||araddr+(arlen+1)*32>8192)$fatal(1,"bad AR burst");
                ractive<=1;rptr<=araddr/32;rleft<=arlen+1;
            end
            if(rvalid&&rready)begin rvalid<=0;read_beats<=read_beats+1;end
            if(ractive&&(!rvalid||rready)&&random_state[3])begin
                rdata<=memory[rptr];rvalid<=1;rlast<=rleft==1;rptr<=rptr+1;rleft<=rleft-1;
                if(rleft==1)ractive<=0;
            end
            if(dut.ddr_pipe_rst&&(wactive||bvalid||ractive||rvalid))$fatal(1,"reset with unfinished AXI transaction");
        end
    end
    function [255:0] pattern(input integer index);
        integer lane;begin for(lane=0;lane<4;lane=lane+1)pattern[lane*64+:64]=index*4+lane;end
    endfunction
    integer played=0,rx_beat=0,rx_packets=0,checked=0;
    assign dac_ready=played<16*255;
    always @(posedge dac)if(!rst&&dac_valid&&dac_ready)played<=played+1;
    always @(negedge eth)rx_ready=random_state[11]|random_state[12];
    always @(posedge eth)if(!rst&&rx_valid&&rx_ready)begin
        if(rx_keep!=32'hffffffff)$fatal(1,"RX keep");
        if(rx_beat==0)begin
            if(rx_data[15:0]!=16'h4753||rx_data[31:24]!=2||rx_data[63:48]!=2040||
               rx_data[127:64]!=rx_packets||rx_data[191:128]!=rx_packets*2040||rx_last)$fatal(1,"RX header");
            rx_beat<=1;
        end else begin
            if(rx_data!==((checked/255==5)?256'd0:pattern(checked)))$fatal(1,"CDC loop sample mismatch beat=%0d",checked);
            if(rx_last!=(rx_beat==255))$fatal(1,"RX framing");
            checked<=checked+1;
            if(rx_beat==255)begin rx_beat<=0;rx_packets<=rx_packets+1;end else rx_beat<=rx_beat+1;
        end
    end
    task send_beat(input [255:0] value,input last);
        begin
            repeat(random_state[5:4])@(negedge eth);
            tx_data=value;tx_last=last;tx_valid=1;
            @(posedge eth);while(!tx_ready)@(posedge eth);
            @(negedge eth);tx_valid=0;
        end
    endtask
    task send_packet(input integer number);
        reg [255:0] header;integer i;
        begin
            header=0;header[15:0]=16'h4753;header[23:16]=1;header[31:24]=1;header[63:48]=2040;
            header[127:64]=number;header[191:128]=number*2040;header[199:192]=1;
            send_beat(header,0);for(i=0;i<255;i=i+1)send_beat(pattern(number*255+i),i==254);
        end
    endtask
    integer sent;
    initial begin
        repeat(64)@(negedge eth);rst=0;enable=1;wait(armed);
        // Wait for reset release and coherent configuration in every domain.
        repeat(128)@(negedge eth);
        for(sent=0;sent<16;sent=sent+1)begin
            if(sent!=5)send_packet(sent);if(sent==6)send_packet(5);
        end
        wait(rx_packets==16);repeat(128)@(negedge eth);
        if(axi_errors||underflows||overflows||halted||seq_errors!=2)$fatal(1,"counts U=%0d O=%0d S=%0d",underflows,overflows,seq_errors);
        if(checked!=4080||consumed!=32640)$fatal(1,"sample totals checked=%0d consumed=%0d",checked,consumed);
        enable=0;wait(!busy);repeat(128)@(negedge eth);
        if(seq_errors!=2)$fatal(1,"stop discarded final diagnostics");
        $display("FABRIC_TEST_PASS samples=32640 packets=16 ring_wraps=15 clocks=4 exact_compare=1 stop_drained=1");$finish;
    end
    initial begin #3000000;$fatal(1,"fabric timeout packets=%0d played=%0d armed=%b",rx_packets,played,armed);end
endmodule
