`timescale 1ns/1ps
module tb_stream_bist;
    reg clk=0,rst=1,enable=0,clear=0;reg [1:0] mode=0;
    always #1.666667 clk=~clk;
    wire idle;wire [63:0] written_bytes,read_bytes,cycles,window_written,window_read;
    wire [31:0] compare_errors,axi_errors;
    wire [12:0] awaddr,araddr;wire [7:0] awlen,arlen;wire [2:0] awsize,arsize;wire [1:0] awburst,arburst;
    wire awvalid,awready,wvalid,wready,wlast,bready,arvalid,arready,rready;
    wire [255:0] wdata;wire [31:0] wstrb;reg bvalid=0,rvalid=0,rlast=0;reg [255:0] rdata=0;
    stream_ddr_bist #(.ADDR_WIDTH(13),.WINDOW_CYCLES(64)) dut(
        .clk(clk),.rst(rst),.enable(enable),.clear(clear),.calibrated(!rst),.mode(mode),.idle(idle),
        .written_bytes(written_bytes),.read_bytes(read_bytes),.cycles(cycles),.window_written_bytes(window_written),
        .window_read_bytes(window_read),.compare_errors(compare_errors),.axi_errors(axi_errors),
        .axi_awaddr(awaddr),.axi_awlen(awlen),.axi_awsize(awsize),.axi_awburst(awburst),.axi_awvalid(awvalid),.axi_awready(awready),
        .axi_wdata(wdata),.axi_wstrb(wstrb),.axi_wlast(wlast),.axi_wvalid(wvalid),.axi_wready(wready),.axi_bresp(2'd0),.axi_bvalid(bvalid),.axi_bready(bready),
        .axi_araddr(araddr),.axi_arlen(arlen),.axi_arsize(arsize),.axi_arburst(arburst),.axi_arvalid(arvalid),.axi_arready(arready),
        .axi_rdata(rdata),.axi_rresp(2'd0),.axi_rlast(rlast),.axi_rvalid(rvalid),.axi_rready(rready));
    reg [255:0] memory[0:255];reg [31:0] random_state=32'h47ff2301;
    reg wactive=0,ractive=0;integer wptr=0,rptr=0,wleft=0,rleft=0;reg corrupt=0;
    assign awready=!wactive&&!bvalid&&random_state[0];assign wready=wactive&&random_state[1];
    assign arready=!ractive&&!rvalid&&random_state[2];
    always @(posedge clk)begin
        random_state<={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        if(!rst)begin
            if(awvalid&&awready)begin
                if(awlen!=15||awsize!=5||awburst!=1||awaddr[8:0]!=0)$fatal(1,"BIST AW");
                wactive<=1;wptr<=awaddr/32;wleft<=16;
            end
            if(wvalid&&wready)begin
                if(wstrb!=32'hffffffff||wlast!=(wleft==1))$fatal(1,"BIST W");
                memory[wptr]<=wdata;wptr<=wptr+1;wleft<=wleft-1;
                if(wlast)begin wactive<=0;bvalid<=1;end
            end
            if(bvalid&&bready)bvalid<=0;
            if(arvalid&&arready)begin
                if(arlen!=15||arsize!=5||arburst!=1||araddr[8:0]!=0)$fatal(1,"BIST AR");
                ractive<=1;rptr<=araddr/32;rleft<=16;
            end
            if(rvalid&&rready)rvalid<=0;
            if(ractive&&(!rvalid||rready)&&random_state[3])begin
                rdata<=memory[rptr]^(corrupt?256'd1:256'd0);rvalid<=1;rlast<=rleft==1;rptr<=rptr+1;rleft<=rleft-1;
                if(rleft==1)ractive<=0;
            end
            if(clear&&(wactive||bvalid||ractive||rvalid))$fatal(1,"BIST reset with pending transaction");
        end
    end
    task stop_and_clear;
        begin
            @(negedge clk);enable=0;wait(idle);repeat(4)@(negedge clk);
            clear=1;@(negedge clk);clear=0;
        end
    endtask
    initial begin
        repeat(16)@(negedge clk);rst=0;mode=1;enable=1;
        wait(written_bytes>=8192*3);@(negedge clk);enable=0;wait(idle);
        if(read_bytes!=0||compare_errors||axi_errors||window_written==0)$fatal(1,"write-only BIST");
        stop_and_clear();mode=2;enable=1;
        wait(read_bytes>=8192*3);@(negedge clk);enable=0;wait(idle);
        if(written_bytes!=0||compare_errors||axi_errors||window_read==0)$fatal(1,"read-only BIST");
        stop_and_clear();mode=3;enable=1;
        wait(read_bytes>=8192*10);@(negedge clk);enable=0;wait(idle);
        if(compare_errors||axi_errors||window_written==0||window_read==0)$fatal(1,"simultaneous BIST");
        stop_and_clear();mode=2;corrupt=1;enable=1;
        wait(read_bytes>=512);@(negedge clk);enable=0;wait(idle);
        if(compare_errors!=read_bytes/32)$fatal(1,"BIST fault counter expected=%0d got=%0d",read_bytes/32,compare_errors);
        $display("BIST_TEST_PASS modes=3 ring_wraps=16 injected_mismatch_exact=1 stop_drained=1");$finish;
    end
    initial begin #1000000;$fatal(1,"BIST timeout");end
endmodule
