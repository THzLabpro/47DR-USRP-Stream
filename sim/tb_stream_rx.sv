`timescale 1ns/1ps
module tb_stream_rx;
    reg clk=0;always #2 clk=~clk;reg rst=1;
    reg [255:0] data=0;reg valid=0,ready=0;
    wire [255:0] output_data;wire [31:0] keep;wire outvalid,last;
    wire [31:0] overflow;wire [2:0] occupied;wire [63:0] samples;
    stream_rx_packet_fifo #(.PACKET_SLOTS(4)) dut(.clk(clk),.rst(rst),.s_data(data),.s_valid(valid),
        .status_flags(3'd0),.m_data(output_data),.m_keep(keep),.m_valid(outvalid),.m_ready(ready),
        .m_last(last),.overflow_cnt(overflow),.occupied_packets(occupied),.source_samples(samples));
    integer checked_packets=0,checked_beats=0,current_beat=0;
    reg [63:0] current_packet;
    always @(posedge clk)if(!rst&&outvalid&&ready)begin
        if(current_beat==0)begin
            if(output_data[15:0]!=16'h4753||output_data[31:24]!=2||output_data[63:48]!=2040)$fatal(1,"RX header");
            current_packet=output_data[127:64];
            if(output_data[191:128]!=current_packet*2040)$fatal(1,"RX timeline");
            if(current_packet!=(checked_packets<4?checked_packets:checked_packets+2))$fatal(1,"RX packet seq");
            current_beat=1;
        end else begin
            if(output_data!==(current_packet*255+current_beat-1))$fatal(1,"RX payload");
            if(last!=(current_beat==255)||keep!=32'hffffffff)$fatal(1,"RX last/keep");
            checked_beats=checked_beats+1;
            if(last)begin current_beat=0;checked_packets=checked_packets+1;end
            else current_beat=current_beat+1;
        end
    end
    task send_packets(input integer first,input integer count);
        integer p,b;
        begin for(p=first;p<first+count;p=p+1)for(b=0;b<255;b=b+1)begin
            @(negedge clk);valid=1;data=p*255+b;
        end
        @(negedge clk);valid=0;end
    endtask
    initial begin
        repeat(4)@(negedge clk);rst=0;
        send_packets(0,6);
        if(overflow!=2)$fatal(1,"whole-packet overflow count %d",overflow);
        ready=1;wait(checked_packets==4);
        send_packets(6,2);wait(checked_packets==6);
        repeat(4)@(posedge clk);
        if(samples!=8*2040||occupied!=0||overflow!=2)$fatal(1,"RX accounting");
        $display("RX_TEST_PASS packets=6 payload_beats=1530 dropped_packets=2 recovery=1");$finish;
    end
    initial begin #100000;$fatal(1,"RX timeout");end
endmodule
