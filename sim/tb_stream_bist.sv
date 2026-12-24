`timescale 1ns/1ps
module tb_stream_bist;
    reg clk=0,rst=1,enable=0,clear=0;reg [1:0] mode=0;
    always #1.666667 clk=~clk;
    wire idle;wire [63:0] written_bytes,read_bytes,cycles,window_written,window_read;
    wire [31:0] compare_errors,axi_errors;
    wire [17:0] awaddr,araddr;wire [7:0] awlen,arlen;wire [2:0] awsize,arsize;wire [1:0] awburst,arburst;
    wire awvalid,awready,wvalid,wready,wlast,bready,arvalid,arready,rready;
    wire [255:0] wdata;wire [31:0] wstrb;wire bvalid,rvalid,rlast;wire [255:0] rdata;
    stream_ddr_bist #(.ADDR_WIDTH(18),.WINDOW_CYCLES(64)) dut(
        .clk(clk),.rst(rst),.enable(enable),.clear(clear),.calibrated(!rst),.mode(mode),.idle(idle),
        .written_bytes(written_bytes),.read_bytes(read_bytes),.cycles(cycles),.window_written_bytes(window_written),
        .window_read_bytes(window_read),.compare_errors(compare_errors),.axi_errors(axi_errors),
        .axi_awaddr(awaddr),.axi_awlen(awlen),.axi_awsize(awsize),.axi_awburst(awburst),.axi_awvalid(awvalid),.axi_awready(awready),
        .axi_wdata(wdata),.axi_wstrb(wstrb),.axi_wlast(wlast),.axi_wvalid(wvalid),.axi_wready(wready),.axi_bresp(2'd0),.axi_bvalid(bvalid),.axi_bready(bready),
        .axi_araddr(araddr),.axi_arlen(arlen),.axi_arsize(arsize),.axi_arburst(arburst),.axi_arvalid(arvalid),.axi_arready(arready),
        .axi_rdata(rdata),.axi_rresp(2'd0),.axi_rlast(rlast),.axi_rvalid(rvalid),.axi_rready(rready));
    reg corrupt=0;
    integer wbeats,rbeats,max_wout,max_rout,short_writes,merged_packets;
    integer measure_cycles=0,measure_w=0,measure_r=0;
    real utilization;
    stream_test_mig #(.ADDR_WIDTH(18)) mig(.clk(clk),.rst(rst),
        .awaddr(awaddr),.awlen(awlen),.awvalid(awvalid),.awready(awready),
        .wdata(wdata),.wstrb(wstrb),.wlast(wlast),.wvalid(wvalid),.wready(wready),.bvalid(bvalid),.bready(bready),
        .araddr(araddr),.arlen(arlen),.arvalid(arvalid),.arready(arready),.rdata(rdata),.rlast(rlast),.rvalid(rvalid),.rready(rready),
        .corrupt(corrupt),.wbeats(wbeats),.rbeats(rbeats),.max_wout(max_wout),.max_rout(max_rout),
        .short_writes(short_writes),.merged_packets(merged_packets));
    always @(posedge clk)if(!rst)begin
        if(clear&&(mig.awtail!=mig.bhead||mig.artail!=mig.rcompleted||rvalid))$fatal(1,"BIST clear with pending AXI");
        if(mode==3&&arvalid&&arready&&dut.committed-dut.reserved<65536+(arlen+1)*32)$fatal(1,"BIST read lead window");
        if(mode==3&&read_bytes>=65536&&read_bytes<1048576)begin
            measure_cycles<=measure_cycles+1;
            if(wvalid&&wready)measure_w<=measure_w+1;
            if(rvalid&&rready)measure_r<=measure_r+1;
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
        wait(written_bytes>=262144*3);@(negedge clk);enable=0;wait(idle);
        if(read_bytes!=0||compare_errors||axi_errors||window_written==0)$fatal(1,"write-only BIST");
        stop_and_clear();mode=2;enable=1;
        wait(read_bytes>=262144*3);@(negedge clk);enable=0;wait(idle);
        if(written_bytes!=0||compare_errors||axi_errors||window_read==0)$fatal(1,"read-only BIST");
        stop_and_clear();mode=3;enable=1;
        wait(read_bytes>=1048576);@(negedge clk);enable=0;wait(idle);
        if(compare_errors||axi_errors||window_written==0||window_read==0)$fatal(1,"simultaneous BIST");
        utilization=100.0*(measure_w+measure_r)/(2.0*measure_cycles);
        if(utilization<70.0||max_wout!=8||max_rout!=8)$fatal(1,"BIST throughput=%f ow=%0d or=%0d",utilization,max_wout,max_rout);
        $display("BIST_PIPELINE_TEST_PASS r_latency=45 b_latency=20 queue_depth=16 max_wout=%0d max_rout=%0d lead_bytes=65536 utilization_pct=%0.3f utilization_denominator=2_times_steady_cycles cycles=%0d wbeats=%0d rbeats=%0d",max_wout,max_rout,utilization,measure_cycles,measure_w,measure_r);
        stop_and_clear();mode=2;corrupt=1;enable=1;
        wait(read_bytes>=512);@(negedge clk);enable=0;wait(idle);
        if(compare_errors!=read_bytes/32)$fatal(1,"BIST fault counter expected=%0d got=%0d",read_bytes/32,compare_errors);
        $display("BIST_TEST_PASS modes=3 injected_mismatch_exact=1 compare_pipeline_stages=3 stop_drained=1");$finish;
    end
    initial begin #3000000;$fatal(1,"BIST timeout mode=%0d written=%0d read=%0d issue=%0d commit=%0d reserve=%0d ow=%0d pw=%0d or=%0d aw=%b ar=%b",mode,written_bytes,read_bytes,dut.issued_write,dut.committed,dut.reserved,dut.outstanding_w,dut.pending_w,dut.outstanding_r,awvalid,arvalid);end
endmodule
