`timescale 1ns/1ps
module tb_stream_aux;
    reg clk=0; always #2 clk=~clk;
    reg rst=1,force_update=0,credit_ready=0,packet_event=0;
    reg [31:0] credit_interval=100000,credit_packets=0,low_watermark=0,high_watermark=0;
    reg [63:0] level=64'h10000000;
    wire [255:0] credit_data; wire [31:0] credit_keep;
    wire credit_valid,credit_last;
    stream_credit credit_i(
        .clk(clk),.rst(rst),.enable(1'b1),.force_update(force_update),
        .interval_cycles(credit_interval),.packet_interval(credit_packets),.packet_event(packet_event),
        .low_watermark(low_watermark),.high_watermark(high_watermark),
        .consumed_samples(64'h100000001),.ddr_free_bytes(64'h70000000),
        .ddr_level_bytes(level),.underflow_cnt(32'd11),
        .overflow_cnt(32'd12),.seq_err_cnt(32'd13),
        .m_data(credit_data),.m_keep(credit_keep),.m_valid(credit_valid),
        .m_ready(credit_ready),.m_last(credit_last));
    reg running=0,source_valid=0,sink_ready=1;
    reg [255:0] source_data=0;
    wire source_ready,sink_valid;wire [255:0] sink_data;
    wire [63:0] sample_seq,zeros;wire [31:0] underflows;
    stream_playout playout_i(.clk(clk),.rst(rst),.running(running),
        .s_data(source_data),.s_valid(source_valid),.s_ready(source_ready),
        .m_data(sink_data),.m_valid(sink_valid),.m_ready(sink_ready),
        .sample_seq(sample_seq),.underflow_cnt(underflows),.zero_samples(zeros));
    reg [255:0] held;reg [383:0] packet;
    integer n;
    task drain_credit;
        begin
            wait(credit_valid);@(negedge clk);
            if(credit_last||credit_keep!=32'hffffffff)$fatal(1,"triggered credit header");
            credit_ready=1;@(negedge clk);
            if(!credit_last)$fatal(1,"triggered credit framing");
            @(negedge clk);credit_ready=0;
        end
    endtask
    initial begin
        repeat(4)@(negedge clk);rst=0;
        force_update=1;@(negedge clk);force_update=0;
        wait(credit_valid);held=credit_data;
        repeat(5)begin @(negedge clk);if(credit_data!==held||!credit_valid||credit_last)$fatal(1,"credit backpressure");end
        packet[255:0]=credit_data;credit_ready=1;@(negedge clk);
        if(!credit_last||credit_keep!=32'hffff)$fatal(1,"credit tail");
        packet[383:256]=credit_data[127:0];@(negedge clk);credit_ready=0;
        if(packet!=={32'd1,32'd13,32'd12,32'd11,64'h10000000,64'h70000000,64'h100000001,16'd0,16'd0,8'd3,8'd1,16'h4753})$fatal(1,"credit fields");
        credit_interval=0;credit_packets=2;
        packet_event=1;@(negedge clk);packet_event=0;repeat(3)@(negedge clk);
        if(credit_valid)$fatal(1,"early packet-count credit");
        packet_event=1;@(negedge clk);packet_event=0;drain_credit();
        credit_packets=0;low_watermark=1024;level=512;drain_credit();
        high_watermark=4096;level=8192;drain_credit();
        credit_interval=16;drain_credit();credit_interval=0;
        running=1;source_valid=1;source_data=256'h1234;
        repeat(5)@(negedge clk);
        if(underflows||sink_data!=256'h1234)$fatal(1,"playout normal");
        sink_ready=0;held=sink_data;source_data=256'h5678;
        repeat(4)begin @(negedge clk);if(sink_data!==held||source_ready)$fatal(1,"playout stall");end
        sink_ready=1;source_valid=0;repeat(5)@(negedge clk);
        // First resumed handshake consumes the real vector held during stall.
        // Only the following four handshakes consume generated zero vectors.
        if(underflows!=1||sink_data!=0||zeros!=32)$fatal(1,"underflow episode count");
        source_valid=1;repeat(4)@(negedge clk);
        if(sink_data!=256'h5678)$fatal(1,"underflow recovery");
        source_valid=0;repeat(2)@(negedge clk);
        if(underflows!=2)$fatal(1,"second underflow episode");
        $display("AUX_TEST_PASS credit_bytes=48 credit_snapshot=1 underflow_episodes=2 backpressure=1");$finish;
    end
    initial begin #10000;$fatal(1,"aux timeout");end
endmodule
