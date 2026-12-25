`timescale 1ns/1ps
module ring_legacy_case #(parameter ADDR_WIDTH=12,parameter SEED_WRAP=0)(output reg done=0);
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
            dut.write_reserved_bytes=CAPACITY-4096;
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
        done=1;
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
    initial begin #2000000;$fatal(1,"ring timeout compared=%0d sent=%0d written=%0d read=%0d level=%0d running=%b",compared,sent,written,read_beats,level,running);end
endmodule

module tb_stream_axi_ring_capacity;
    wire done;ring_legacy_case #(.ADDR_WIDTH(31),.SEED_WRAP(1)) test_i(done);
    initial begin wait(done);$finish;end
endmodule

// Ordered, same-ID MIG model. Sixteen command slots, 45-cycle AR latency,
// 20-cycle B latency and deterministic pseudo-random channel backpressure.
module stream_test_mig #(parameter ADDR_WIDTH=18,parameter SHARED=0)(
    input wire clk,rst,
    input wire [ADDR_WIDTH-1:0] awaddr,input wire [7:0] awlen,input wire awvalid,output wire awready,
    input wire [255:0] wdata,input wire [31:0] wstrb,input wire wlast,wvalid,output wire wready,
    output wire bvalid,input wire bready,
    input wire [ADDR_WIDTH-1:0] araddr,input wire [7:0] arlen,input wire arvalid,output wire arready,
    output reg [255:0] rdata=0,output reg rlast=0,rvalid=0,input wire rready,
    input wire corrupt,
    output integer wbeats=0,rbeats=0,max_wout=0,max_rout=0,short_writes=0,merged_packets=0
);
    localparam MEMORY_BITS=ADDR_WIDTH>18?12:ADDR_WIDTH;
    reg [255:0] memory[0:(1<<(MEMORY_BITS-5))-1];
    integer awtail=0,awhead=0,btail=0,bhead=0,artail=0,arhead=0;
    integer aw_length[0:15],ar_length[0:15],b_due[0:15],r_due[0:15];
    reg [ADDR_WIDTH-1:0] aw_address[0:15],ar_address[0:15];
    integer cycle=0,araccepted=0,rcompleted=0;
    reg [31:0] random_state=32'h47ed9821;
    assign awready=(awtail-bhead<16)&&(|random_state[3:0]);
    // Optional shared DQ model: at most one 256-bit transfer per UI clock.
    // A read occupies DQ when fetched from memory, before its AXI output register.
    reg read_dir=0;
    integer turn=0,turns=0,refresh_cycles=0;
    wire refresh=SHARED&&(cycle%2340>=2235); // 350 ns per 7.8 us at 300 MHz
    wire dq_free=!refresh&&turn==0;
    wire read_pending=artail!=arhead&&cycle>=r_due[arhead%16];
    wire write_pending=awtail!=awhead;
    assign wready=write_pending&&(SHARED?(dq_free&&!read_dir):(|random_state[7:4]));
    wire fetch=read_pending&&(!rvalid||rready)&&(SHARED?(dq_free&&read_dir):(|random_state[15:12]));
    always @(posedge clk)begin
        if(rst)begin read_dir<=0;turn<=0;turns<=0;refresh_cycles<=0;end
        else if(SHARED)begin
            if(refresh)refresh_cycles<=refresh_cycles+1;
            else if(turn!=0)turn<=turn-1;
            else if((read_dir&&write_pending&&(!read_pending||(fetch&&ar_length[arhead%16]==1)))||
                    (!read_dir&&read_pending&&(!write_pending||(wvalid&&wready&&wlast))))begin
                read_dir<=!read_dir;turn<=4;turns<=turns+1;
            end
            if((fetch&&wvalid&&wready)||(!dq_free&&(fetch||(wvalid&&wready))))$fatal(1,"DQ collision");
        end
    end
    assign arready=(artail-rcompleted<16)&&(|random_state[11:8]);
    assign bvalid=(btail!=bhead)&&(cycle>=b_due[bhead%16]);
    always @(posedge clk)begin
        if(rst)begin
            awtail<=0;awhead<=0;btail<=0;bhead<=0;artail<=0;arhead<=0;cycle<=0;
            araccepted<=0;rcompleted<=0;wbeats<=0;rbeats<=0;max_wout<=0;max_rout<=0;
            short_writes<=0;merged_packets<=0;rvalid<=0;rlast<=0;
        end else begin
            cycle<=cycle+1;
            random_state<={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
            if(awtail-bhead>max_wout)max_wout<=awtail-bhead;
            if(araccepted-rcompleted>max_rout)max_rout<=araccepted-rcompleted;
            if(awvalid&&awready)begin
                if(awaddr[4:0]!=0||awaddr[11:0]+(awlen+1)*32>4096||
                   {1'b0,awaddr}+(awlen+1)*32>(64'd1<<ADDR_WIDTH))$fatal(1,"queued MIG AW boundary");
                aw_address[awtail%16]<=awaddr;aw_length[awtail%16]<=awlen+1;awtail<=awtail+1;
                if(awlen<63)short_writes<=short_writes+1;
                if((awaddr/32)%255+awlen+1>255)merged_packets<=merged_packets+1;
            end
            if(wvalid&&wready)begin
                if(wstrb!=32'hffffffff||wlast!=(aw_length[awhead%16]==1))$fatal(1,"queued MIG WLAST");
                memory[(aw_address[awhead%16]>>5)&((1<<(MEMORY_BITS-5))-1)]<=wdata;
                aw_address[awhead%16]<=aw_address[awhead%16]+32;
                aw_length[awhead%16]<=aw_length[awhead%16]-1;wbeats<=wbeats+1;
                if(wlast)begin
                    awhead<=awhead+1;b_due[btail%16]<=cycle+20;btail<=btail+1;
                end
            end
            if(bvalid&&bready)bhead<=bhead+1;
            if(arvalid&&arready)begin
                if(araddr[4:0]!=0||araddr[11:0]+(arlen+1)*32>4096||
                   {1'b0,araddr}+(arlen+1)*32>(64'd1<<ADDR_WIDTH))$fatal(1,"queued MIG AR boundary");
                ar_address[artail%16]<=araddr;ar_length[artail%16]<=arlen+1;
                r_due[artail%16]<=cycle+45;artail<=artail+1;araccepted<=araccepted+1;
            end
            if(rvalid&&rready)begin
                rvalid<=0;rbeats<=rbeats+1;if(rlast)rcompleted<=rcompleted+1;
            end
            if(fetch)begin
                rdata<=memory[(ar_address[arhead%16]>>5)&((1<<(MEMORY_BITS-5))-1)]^(corrupt?256'd1:256'd0);
                rvalid<=1;rlast<=ar_length[arhead%16]==1;
                ar_address[arhead%16]<=ar_address[arhead%16]+32;ar_length[arhead%16]<=ar_length[arhead%16]-1;
                if(ar_length[arhead%16]==1)arhead<=arhead+1;
            end
        end
    end
endmodule

module ring_pipeline_case #(parameter SHARED=0)(output reg done=0);
    localparam TOTAL=128*255;
    reg clk=0,rst=1,enable=1;always #1.666667 clk=~clk;
    reg [255:0] data=0;reg valid=0;wire ready,output_valid;wire [255:0] result;
    wire [17:0] awaddr,araddr;wire [7:0] awlen,arlen;
    wire awvalid,awready,wvalid,wready,wlast,bvalid,bready,arvalid,arready,rvalid,rready,rlast,idle;
    wire [255:0] wdata,rdata;wire [31:0] wstrb,errors;wire [18:0] level,free_bytes;
    integer sent=0,received=0,wbeats,rbeats,max_wout,max_rout,short_writes,merged_packets;
    integer measure_cycles=0,measure_w=0,measure_r=0;
    real utilization;
    stream_axi_ring #(.ADDR_WIDTH(18)) dut(.clk(clk),.rst(rst),.enable(enable),.calibrated(!rst),.start_watermark_bytes(19'd32768),
        .s_data(data),.s_valid(valid),.s_ready(ready),.s_last(sent%255==254),
        .m_data(result),.m_valid(output_valid),.m_ready(1'b1),.idle(idle),.axi_error_cnt(errors),.level_bytes(level),.free_bytes(free_bytes),
        .axi_awaddr(awaddr),.axi_awlen(awlen),.axi_awvalid(awvalid),.axi_awready(awready),
        .axi_wdata(wdata),.axi_wstrb(wstrb),.axi_wlast(wlast),.axi_wvalid(wvalid),.axi_wready(wready),
        .axi_bresp(2'd0),.axi_bvalid(bvalid),.axi_bready(bready),
        .axi_araddr(araddr),.axi_arlen(arlen),.axi_arvalid(arvalid),.axi_arready(arready),
        .axi_rdata(rdata),.axi_rresp(2'd0),.axi_rlast(rlast),.axi_rvalid(rvalid),.axi_rready(rready));
    stream_test_mig #(.SHARED(SHARED)) mig(.clk(clk),.rst(rst),.awaddr(awaddr),.awlen(awlen),.awvalid(awvalid),.awready(awready),
        .wdata(wdata),.wstrb(wstrb),.wlast(wlast),.wvalid(wvalid),.wready(wready),.bvalid(bvalid),.bready(bready),
        .araddr(araddr),.arlen(arlen),.arvalid(arvalid),.arready(arready),.rdata(rdata),.rlast(rlast),.rvalid(rvalid),.rready(rready),
        .corrupt(1'b0),.wbeats(wbeats),.rbeats(rbeats),.max_wout(max_wout),.max_rout(max_rout),.short_writes(short_writes),.merged_packets(merged_packets));
    function [255:0] pattern(input integer n);
        begin for(integer j=0;j<4;j=j+1)pattern[j*64+:64]=n*4+j;end
    endfunction
    always @(posedge clk)if(!rst)begin
        if(wvalid&&wready&&wdata!==pattern(wbeats))$fatal(1,"pipeline write mismatch beat=%0d",wbeats);
        if(output_valid)begin
            if(result!==pattern(received))$fatal(1,"pipeline read mismatch beat=%0d",received);
            received<=received+1;
        end
        if(received>=2048&&received<TOTAL-2048)begin
            measure_cycles<=measure_cycles+1;
            if(wvalid&&wready)measure_w<=measure_w+1;
            if(rvalid&&rready)measure_r<=measure_r+1;
        end
        if(rvalid&&!rready)$fatal(1,"reserved read data backpressured");
    end
    task send_range(input integer first,input integer count);
        begin for(sent=first;sent<first+count;sent=sent+1)begin
            @(negedge clk);data=pattern(sent);valid=1;
            @(posedge clk);while(!ready)@(posedge clk);
        end
        @(negedge clk);valid=0;end
    endtask
    initial begin
        repeat(32)@(negedge clk);rst=0;
        send_range(0,TOTAL);wait(received==TOTAL);repeat(32)@(negedge clk);
        if(SHARED)begin
            // Include start-up, fill and final drain. Each payload word costs two DQ transfers.
            utilization=100.0*(wbeats+rbeats)/mig.cycle;
            if(wbeats!=TOTAL||rbeats!=TOTAL||errors||level||mig.turns==0||mig.refresh_cycles==0||
               utilization>100.0||0.768*utilization<32.0)$fatal(1,"shared DDR throughput/accounting");
            $display("DDR_SHARED_TEST_PASS cycles=%0d wbeats=%0d rbeats=%0d turns=%0d refresh_cycles=%0d efficiency_pct=%0.3f aggregate_Gbps=%0.3f payload_Gbps=%0.3f",mig.cycle,wbeats,rbeats,mig.turns,mig.refresh_cycles,utilization,0.768*utilization,0.384*utilization);
            done=1;
        end else begin
        utilization=100.0*(measure_w+measure_r)/(2.0*measure_cycles);
        if(utilization<70.0||max_wout<2||max_rout<2||errors||level||merged_packets==0||short_writes!=0)
            $fatal(1,"pipeline utilization=%f ow=%0d or=%0d err=%0d level=%0d merged=%0d short=%0d",utilization,max_wout,max_rout,errors,level,merged_packets,short_writes);
        // Disable before the 64-cycle tail timer expires, then verify all 37
        // already accepted words reach DDR and every accepted AXI burst drains.
        send_range(TOTAL,37);enable=0;wait(idle);repeat(8)@(negedge clk);
        if(wbeats!=TOTAL+37||dut.committed_bytes!=19'((TOTAL+37)*32)||short_writes!=1||errors)$fatal(1,"STOP tail drain");
        $display("RING_PIPELINE_TEST_PASS r_latency=45 b_latency=20 queue_depth=16 max_wout=%0d max_rout=%0d utilization_pct=%0.3f utilization_denominator=2_times_steady_cycles cycles=%0d wbeats=%0d rbeats=%0d exact_samples=%0d merged_bursts=%0d stop_tail_beats=37",max_wout,max_rout,utilization,measure_cycles,measure_w,measure_r,TOTAL*8,merged_packets);
        done=1;
        end
    end
    initial begin #2000000;$fatal(1,"pipeline timeout sent=%0d received=%0d",sent,received);end
endmodule
module tb_stream_ddr_shared;
    wire done;ring_pipeline_case #(.SHARED(1)) test_i(done);
    initial begin wait(done);$finish;end
endmodule
module tb_stream_axi_ring;
    wire legacy_done,pipeline_done;
    ring_legacy_case legacy(legacy_done);
    ring_pipeline_case pipeline(pipeline_done);
    initial begin wait(legacy_done&&pipeline_done);$display("AXI_RING_TEST_PASS cases=2");$finish;end
endmodule
