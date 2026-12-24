`timescale 1ns/1ps
module tb_stream_ingress;
    reg clk=0;always #2 clk=~clk;
    reg rst=1,stop_on_gap=0;
    reg [255:0] data=0;reg valid=0,last=0;wire ready;
    wire [255:0] output_data;wire output_valid,output_last;reg output_ready=1;
    wire [31:0] seq_errors,malformed;wire halted;wire [63:0] expected_sample;
    stream_ingress dut(.clk(clk),.rst(rst),.stop_on_gap(stop_on_gap),.s_data(data),
        .s_keep(32'hffffffff),.s_valid(valid),.s_ready(ready),.s_last(last),
        .m_data(output_data),.m_valid(output_valid),.m_ready(output_ready),.m_last(output_last),
        .seq_err_cnt(seq_errors),.malformed_cnt(malformed),.halted(halted),.expected_sample(expected_sample));
    reg [255:0] expected[0:15];integer checked=0;
    always @(posedge clk)if(!rst&&output_valid&&output_ready)begin
        if(output_data!==expected[checked])$fatal(1,"ingress mismatch index=%0d",checked);
        checked<=checked+1;
    end
    task beat(input [255:0] value,input is_last);
        begin @(negedge clk);data=value;last=is_last;valid=1;
            @(posedge clk);while(!ready)@(posedge clk);
            @(negedge clk);valid=0;end
    endtask
    task header(input [63:0] packet,input [63:0] sample);
        reg [255:0] h;
        begin h=0;h[15:0]=16'h4753;h[23:16]=1;h[31:24]=1;h[63:48]=8;
            h[127:64]=packet;h[191:128]=sample;h[199:192]=1;beat(h,0);end
    endtask
    initial begin
        expected[0]=1;expected[1]=0;expected[2]=3;expected[3]=4;
        repeat(4)@(negedge clk);rst=0;
        header(0,0);beat(1,1);
        header(2,16);beat(3,1);
        header(1,8);beat(2,1);
        header(3,24);beat(4,1);
        repeat(4)@(posedge clk);
        if(checked!=4 || seq_errors!=2 || malformed || expected_sample!=32)$fatal(1,"ingress counters");
        stop_on_gap=1;header(5,40);repeat(4)@(posedge clk);
        if(!halted||seq_errors!=3)$fatal(1,"stop policy");
        $display("INGRESS_TEST_PASS compared_beats=4 gap_zero_fill=1 late_drop=1 stop_policy=1");$finish;
    end
    initial begin #10000;$fatal(1,"ingress timeout");end
endmodule
