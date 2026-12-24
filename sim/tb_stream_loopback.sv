`timescale 1ns/1ps
module tb_stream_loopback;
    reg clk=0;always #1.666667 clk=~clk;
    reg rst=1;
    wire s_ready,m_valid;wire s_valid,m_ready;wire [255:0] s_data;wire s_last;
    wire [255:0] m_data;
    wire running;wire [31:0] errors;wire [12:0] level,free_bytes;wire [63:0] consumed;
    wire [11:0] awaddr,araddr;wire [7:0] awlen,arlen;wire [2:0] awsize,arsize;
    wire [1:0] awburst,arburst;wire awvalid,awready,wvalid,wready,wlast,bready;
    wire [255:0] wdata;wire [31:0] wstrb;reg bvalid=0;
    wire arvalid,arready,rready;reg rvalid=0,rlast=0;reg [255:0] rdata;
    stream_axi_ring #(.ADDR_WIDTH(12),.FIFO_DEPTH(64)) dut(
        .clk(clk),.rst(rst),.enable(1'b1),.calibrated(!rst),.start_watermark_bytes(13'd512),
        .s_data(s_data),.s_valid(s_valid),.s_ready(s_ready),.s_last(s_last),
        .m_data(m_data),.m_valid(m_valid),.m_ready(m_ready),.running(running),.axi_error_cnt(errors),
        .level_bytes(level),.free_bytes(free_bytes),.consumed_samples(consumed),
        .axi_awaddr(awaddr),.axi_awlen(awlen),.axi_awsize(awsize),.axi_awburst(awburst),
        .axi_awvalid(awvalid),.axi_awready(awready),.axi_wdata(wdata),.axi_wstrb(wstrb),
        .axi_wlast(wlast),.axi_wvalid(wvalid),.axi_wready(wready),.axi_bresp(2'd0),
        .axi_bvalid(bvalid),.axi_bready(bready),.axi_araddr(araddr),.axi_arlen(arlen),
        .axi_arsize(arsize),.axi_arburst(arburst),.axi_arvalid(arvalid),.axi_arready(arready),
        .axi_rdata(rdata),.axi_rresp(2'd0),.axi_rlast(rlast),.axi_rvalid(rvalid),.axi_rready(rready));
    reg [255:0] memory[0:127];
    reg [31:0] random_state=32'h47532026;
    reg wactive=0,ractive=0;
    integer wptr=0,rptr=0,wleft=0,rleft=0;
    integer written=0,read_beats=0,compared=0,bursts=0;
    reg [255:0] stalled_data;reg was_stalled=0;
    assign awready=!wactive&&!bvalid&&random_state[0];
    assign wready=wactive&&random_state[1];
    assign arready=!ractive&&!rvalid&&random_state[2];
    function [255:0] pattern(input integer index);
        integer lane;
        begin for(lane=0;lane<4;lane=lane+1)pattern[lane*64+:64]=index*4+lane;end
    endfunction
    always @(posedge clk)begin
        random_state<={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        if(!rst)begin
            if(level+free_bytes!=4096)$fatal(1,"credit conservation");
            if(awvalid&&awready)begin
                if(awaddr[4:0]!=0||awsize!=5||awburst!=1||awaddr+(awlen+1)*32>4096)$fatal(1,"bad AW burst");
                wactive<=1;wptr<=awaddr/32;wleft<=awlen+1;bursts<=bursts+1;
            end
            if(wvalid&&wready)begin
                if(wstrb!=32'hffffffff||wlast!=(wleft==1))$fatal(1,"bad W burst");
                memory[wptr]<=wdata;wptr<=wptr+1;wleft<=wleft-1;written<=written+1;
                if(wlast)begin wactive<=0;bvalid<=1;end
            end
            if(bvalid&&bready)bvalid<=0;
            if(arvalid&&arready)begin
                if(araddr[4:0]!=0||arsize!=5||arburst!=1||araddr+(arlen+1)*32>4096)$fatal(1,"bad AR burst");
                ractive<=1;rptr<=araddr/32;rleft<=arlen+1;
            end
            if(rvalid&&rready)begin rvalid<=0;read_beats<=read_beats+1;end
            if(ractive&&(!rvalid||rready)&&random_state[3])begin
                rdata<=memory[rptr];rvalid<=1;rlast<=rleft==1;rptr<=rptr+1;rleft<=rleft-1;
                if(rleft==1)ractive<=0;
            end
            if(was_stalled && (!m_valid||m_data!==stalled_data))$fatal(1,"AXIS changed under backpressure");
            was_stalled<=m_valid&&!m_ready;stalled_data<=m_data;
            if(m_valid&&m_ready)begin
                if(m_data!==((compared/255==5)?256'd0:pattern(compared)))$fatal(1,"sample mismatch beat=%0d",compared);
                compared<=compared+1;
            end
        end
    end
    reg [255:0] udp_data=0;reg udp_valid=0,udp_last=0;wire udp_ready;
    wire [31:0] sequence_errors,malformed;wire halted;wire [63:0] expected_sample;
    stream_ingress ingress_i(.clk(clk),.rst(rst),.stop_on_gap(1'b0),
        .s_data(udp_data),.s_keep(32'hffffffff),.s_valid(udp_valid),.s_ready(udp_ready),.s_last(udp_last),
        .m_data(s_data),.m_valid(s_valid),.m_ready(s_ready),.m_last(s_last),
        .seq_err_cnt(sequence_errors),.malformed_cnt(malformed),.halted(halted),.expected_sample(expected_sample));
    wire [255:0] play_data;wire play_valid;wire play_ready;
    wire [63:0] play_seq,zero_samples;wire [31:0] underflows;
    integer play_ticks=0;reg [2:0] pace=0;
    always @(posedge clk)if(rst)pace<=0;else pace<=pace+1'b1;
    assign play_ready=pace==0&&play_ticks<32*255;
    always @(posedge clk)if(!rst&&play_valid&&play_ready)play_ticks<=play_ticks+1;
    stream_playout playout_i(.clk(clk),.rst(rst),.running(running&&consumed<65280),
        .s_data(m_data),.s_valid(m_valid),.s_ready(m_ready),
        .m_data(play_data),.m_valid(play_valid),.m_ready(play_ready),
        .sample_seq(play_seq),.underflow_cnt(underflows),.zero_samples(zero_samples));
    wire [255:0] rx_data;wire [31:0] rx_keep;wire rx_valid,rx_last;
    reg rx_ready=0;wire [31:0] overflows;wire [2:0] occupied;wire [63:0] source_samples;
    stream_rx_packet_fifo #(.PACKET_SLOTS(4)) rx_i(.clk(clk),.rst(rst),
        .s_data(play_data),.s_valid(play_valid&&play_ready),.status_flags(3'd0),
        .m_data(rx_data),.m_keep(rx_keep),.m_valid(rx_valid),.m_ready(rx_ready),.m_last(rx_last),
        .overflow_cnt(overflows),.occupied_packets(occupied),.source_samples(source_samples));
    integer rx_beat=0,rx_packet=0,rx_checked=0;
    always @(negedge clk)rx_ready=random_state[11]|random_state[12];
    always @(posedge clk)if(!rst&&rx_valid&&rx_ready)begin
        if(rx_keep!=32'hffffffff)$fatal(1,"loopback keep");
        if(rx_beat==0)begin
            if(rx_data[15:0]!=16'h4753||rx_data[31:24]!=2||rx_data[63:48]!=2040||
               rx_data[127:64]!=rx_packet||rx_data[191:128]!=rx_packet*2040||rx_last)$fatal(1,"RX header");
            rx_beat<=1;
        end else begin
            if(rx_data!==((rx_checked/255==5)?256'd0:pattern(rx_checked)))$fatal(1,"digital loopback sample mismatch beat=%0d",rx_checked);
            if(rx_last!=(rx_beat==255))$fatal(1,"RX packet framing");
            rx_checked<=rx_checked+1;
            if(rx_beat==255)begin rx_beat<=0;rx_packet<=rx_packet+1;end
            else rx_beat<=rx_beat+1;
        end
    end
    task udp_beat(input [255:0] value,input is_last);
        begin
            repeat(random_state[6:5])@(negedge clk);
            udp_data=value;udp_last=is_last;udp_valid=1;
            @(posedge clk);while(!udp_ready)@(posedge clk);
            @(negedge clk);udp_valid=0;
        end
    endtask
    task send_packet(input integer number);
        reg [255:0] header;integer i;
        begin
            header=0;header[15:0]=16'h4753;header[23:16]=1;header[31:24]=1;header[63:48]=2040;
            header[127:64]=number;header[191:128]=number*2040;header[199:192]=1;
            udp_beat(header,0);
            for(i=0;i<255;i=i+1)udp_beat(pattern(number*255+i),i==254);
        end
    endtask
    integer sent;
    initial begin
        repeat(8)@(negedge clk);rst=0;
        for(sent=0;sent<32;sent=sent+1)begin
            if(sent!=5)send_packet(sent);
            if(sent==6)send_packet(5);
        end
        wait(rx_packet==32);repeat(20)@(posedge clk);
        if(errors||underflows||overflows||malformed||halted||sequence_errors!=2)$fatal(1,"loopback final counts U=%0d O=%0d S=%0d",underflows,overflows,sequence_errors);
        if(rx_checked!=32*255||source_samples!=65280)$fatal(1,"loopback sample count");
        $display("LOOPBACK_TEST_PASS samples=65280 packets=32 ring_wraps=63 gap_zero_fill=1 late_drop=1 mismatch=0");
        $finish;
    end

    initial begin #2000000;$fatal(1,"ring timeout compared=%0d",compared);end
endmodule
