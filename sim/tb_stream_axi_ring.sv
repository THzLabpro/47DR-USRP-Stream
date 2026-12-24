`timescale 1ns/1ps
module tb_stream_axi_ring #(parameter ADDR_WIDTH=12,parameter SEED_WRAP=0);
    localparam [ADDR_WIDTH:0] CAPACITY={1'b1,{ADDR_WIDTH{1'b0}}};
    reg clk=0;always #1.666667 clk=~clk;
    reg rst=1,allow_drain=0;
    wire s_ready,m_valid;reg s_valid=0,m_ready=0;reg [255:0] s_data;reg s_last=0;
    wire [255:0] m_data;
    wire running;wire [31:0] errors;wire [ADDR_WIDTH:0] level,free_bytes;wire [63:0] consumed;
    wire [ADDR_WIDTH-1:0] awaddr,araddr;wire [7:0] awlen,arlen;wire [2:0] awsize,arsize;
    wire [1:0] awburst,arburst;wire awvalid,awready,wvalid,wready,wlast,bready;
    wire [255:0] wdata;wire [31:0] wstrb;reg bvalid=0;
    wire arvalid,arready,rready;reg rvalid=0,rlast=0;reg [255:0] rdata;
    stream_axi_ring #(.ADDR_WIDTH(ADDR_WIDTH),.FIFO_DEPTH(64)) dut(
        .clk(clk),.rst(rst),.enable(1'b1),.calibrated(!rst),.start_watermark_bytes((ADDR_WIDTH+1)'(512)),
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
    reg write_tail_seen=0,write_head_seen=0,read_tail_seen=0,read_head_seen=0;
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
            if(level>CAPACITY||level+free_bytes!=CAPACITY)$fatal(1,"credit conservation");
            if(awvalid&&awready)begin
                if(awaddr[4:0]!=0||awsize!=5||awburst!=1||
                   awaddr+(awlen+1)*32>CAPACITY||awaddr[11:0]+(awlen+1)*32>4096)$fatal(1,"bad AW burst");
                if(awaddr>=CAPACITY-4096)write_tail_seen<=1;
                if(write_tail_seen&&awaddr<4096)write_head_seen<=1;
                wactive<=1;wptr<=awaddr[11:5];wleft<=awlen+1;bursts<=bursts+1;
            end
            if(wvalid&&wready)begin
                if(wstrb!=32'hffffffff||wlast!=(wleft==1))$fatal(1,"bad W burst");
                memory[wptr]<=wdata;wptr<=wptr+1;wleft<=wleft-1;written<=written+1;
                if(wlast)begin wactive<=0;bvalid<=1;end
            end
            if(bvalid&&bready)bvalid<=0;
            if(arvalid&&arready)begin
                if(araddr[4:0]!=0||arsize!=5||arburst!=1||
                   araddr+(arlen+1)*32>CAPACITY||araddr[11:0]+(arlen+1)*32>4096)$fatal(1,"bad AR burst");
                if(araddr>=CAPACITY-4096)read_tail_seen<=1;
                if(read_tail_seen&&araddr<4096)read_head_seen<=1;
                ractive<=1;rptr<=araddr[11:5];rleft<=arlen+1;
            end
            if(rvalid&&rready)begin rvalid<=0;read_beats<=read_beats+1;end
            if(ractive&&(!rvalid||rready)&&random_state[3])begin
                rdata<=memory[rptr];rvalid<=1;rlast<=rleft==1;rptr<=rptr+1;rleft<=rleft-1;
                if(rleft==1)ractive<=0;
            end
            if(was_stalled && (!m_valid||m_data!==stalled_data))$fatal(1,"AXIS changed under backpressure");
            was_stalled<=m_valid&&!m_ready;stalled_data<=m_data;
            if(m_valid&&m_ready)begin
                if(m_data!==pattern(compared))$fatal(1,"sample mismatch beat=%0d",compared);
                compared<=compared+1;
            end
        end
    end
    integer sent;
    initial begin
        repeat(8)@(negedge clk);rst=0;
        if(SEED_WRAP)begin
            // Seed empty ring pointers at the final 4 KiB of the real 2 GiB
            // address range. Sparse storage tests arithmetic and AXI boundaries,
            // without claiming a full-capacity DDR memory/calibration test.
            dut.committed_bytes=CAPACITY-4096;
            dut.read_reserved_bytes=CAPACITY-4096;
            dut.retired_bytes=CAPACITY-4096;
        end
        for(sent=0;sent<4096;sent=sent+1)begin
            repeat(random_state[6:4])@(negedge clk);
            s_data=pattern(sent);s_last=(sent%255==254)||(sent==4095);s_valid=1;
            @(posedge clk);while(!s_ready)@(posedge clk);
            @(negedge clk);s_valid=0;
        end
        wait(compared==4096);repeat(20)@(posedge clk);
        if(errors || level || consumed!=32768)$fatal(1,"final accounting");
        if(SEED_WRAP)begin
            if(!write_head_seen||!read_head_seen)$fatal(1,"2 GiB boundary not exercised");
            $display("RING_CAPACITY_TEST_PASS address_bits=%0d compared_beats=%0d samples=%0d seeded_2GiB_wrap=1 sparse_memory=1",ADDR_WIDTH,compared,compared*8);
        end else
            $display("RING_TEST_PASS compared_beats=%0d samples=%0d wraps=32 bursts=%0d jitter=1 backpressure=1 full_ring_recovery=1",compared,compared*8,bursts);
        $finish;
    end
    initial begin
        if(!SEED_WRAP)begin
            wait(!rst);wait(level==CAPACITY);
            repeat(16)begin
                @(negedge clk);
                if(s_ready||free_bytes!=0||consumed!=0)$fatal(1,"full ring accepted extra data");
            end
        end
        allow_drain=1;
    end
    always @(negedge clk)m_ready=allow_drain&&(random_state[8]|random_state[9]);
    initial begin #2000000;$fatal(1,"ring timeout compared=%0d sent=%0d written=%0d read=%0d level=%0d running=%b ws=%0d rs=%0d commit=%h reserve=%h retired=%h allow=%b watermark=%h enable=%b calibrated=%b rst=%b delta=%h compare=%b",compared,sent,written,read_beats,level,running,dut.ws,dut.rs,dut.committed_bytes,dut.read_reserved_bytes,dut.retired_bytes,allow_drain,dut.start_watermark_bytes,dut.enable,dut.calibrated,dut.rst,dut.committed_bytes-dut.retired_bytes,(dut.committed_bytes-dut.retired_bytes>=dut.start_watermark_bytes));end
endmodule

module tb_stream_axi_ring_capacity;
    tb_stream_axi_ring #(.ADDR_WIDTH(31),.SEED_WRAP(1)) test_i();
endmodule
