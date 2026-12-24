`timescale 1ns/1ps
module tb_stream_control_drop;
    reg clk_eth=0,host_clk=0,rst_eth=1,host_resetn=0;
    always #1.6 clk_eth=~clk_eth;
    always #2.15 host_clk=~host_clk;
    reg inject_eth=0,inject_bad=0;
    integer eth_events=0,bad_events=0,i;
    reg [31:0] previous_count=0;
    awg_eth_bridge #(.MAX_WORDS(16),.RX_FIFO_DEPTH(512),.TX_FIFO_DEPTH(512)) dut(
        .clk_eth(clk_eth),.rst_eth(rst_eth),.host_clk(host_clk),.host_resetn(host_resetn),
        .rx_hdr_valid(1'b0),.rx_src_ip(32'd0),.rx_src_port(16'd0),.rx_length(16'd0),
        .rx_payload_tdata(64'd0),.rx_payload_tkeep(8'd0),.rx_payload_tvalid(1'b0),
        .rx_payload_tlast(1'b0),.rx_payload_tuser(1'b0),
        .tx_hdr_ready(1'b1),.tx_payload_tready(1'b1),
        .m_awready(1'b0),.m_wready(1'b0),.m_bresp(2'd0),.m_bvalid(1'b0),
        .m_arready(1'b0),.m_rdata(32'd0),.m_rresp(2'd0),.m_rvalid(1'b0));
    // Inject event wires directly to isolate the status accumulation pipeline
    // from packet parsing. Packet parsing is checked by its other tests.
    initial begin
        force dut.rx_drop_event_eth=inject_eth;
        force dut.bad_header_drop=inject_bad;
    end
    task settle;
        begin repeat(25)@(negedge host_clk);end
    endtask
    initial begin
        #50;@(negedge clk_eth);rst_eth=0;
        @(negedge host_clk);host_resetn=1;
        fork
            begin
                for(i=0;i<1200;i=i+1)begin
                    @(negedge clk_eth);inject_eth=(i%3!=0);
                    if(inject_eth)eth_events=eth_events+1;
                end
                @(negedge clk_eth);inject_eth=0;
            end
            begin:header_events
                integer j;
                for(j=0;j<850;j=j+1)begin
                    @(negedge host_clk);inject_bad=(j%7<3);
                    if(inject_bad)bad_events=bad_events+1;
                end
                @(negedge host_clk);inject_bad=0;
            end
            begin:monotonic_check
                integer j;
                for(j=0;j<1000;j=j+1)begin
                    @(negedge host_clk);
                    if(dut.rx_dropped_count<previous_count)$fatal(1,"drop count decreased");
                    previous_count=dut.rx_dropped_count;
                end
            end
        join
        settle();
        if(dut.rx_drop_count_eth!=eth_events || dut.rx_dropped_count!=eth_events+bad_events)
            $fatal(1,"drop total actual=%0d expected=%0d",dut.rx_dropped_count,eth_events+bad_events);
        force dut.rx_dropped_count=32'hfffffffd;
        @(negedge host_clk);release dut.rx_dropped_count;
        repeat(5)begin
            @(negedge host_clk);inject_bad=1;
        end
        @(negedge host_clk);inject_bad=0;settle();
        if(dut.rx_dropped_count!=32'hffffffff)$fatal(1,"drop saturation");
        rst_eth=1;host_resetn=0;settle();
        if(dut.rx_dropped_count!=0 || dut.rx_drop_increment!=0)$fatal(1,"drop reset");
        $display("CONTROL_DROP_TEST_PASS eth_events=%0d bad_headers=%0d saturation=1 reset=1",eth_events,bad_events);
        $finish;
    end
    initial begin #50000;$fatal(1,"control drop timeout");end
endmodule
