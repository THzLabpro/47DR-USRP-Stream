`timescale 1ns/1ps
module tb_stream_rx;
    reg clk=0,adc=0;always #1.6 clk=~clk;always #8 adc=~adc;
    reg rst=1;reg [255:0] data=0;reg valid=0,ready=0;
    wire adc_ready,source_valid;wire [255:0] source_data;
    stream_async_fifo #(.DEPTH(1024),.SYNC_RST(1)) adc_cdc(.rst(rst),.s_clk(adc),
        .s_data(data),.s_valid(valid),.s_ready(adc_ready),.m_clk(clk),.m_data(source_data),.m_valid(source_valid),.m_ready(1'b1));
    wire [255:0] output_data;wire [31:0] keep;wire outvalid,last;
    wire [31:0] overflow;wire [7:0] occupied;wire [63:0] samples;
    stream_rx_packet_fifo dut(.clk(clk),.rst(rst),.s_data(source_data),.s_valid(source_valid),
        .status_flags(3'd0),.m_data(output_data),.m_keep(keep),.m_valid(outvalid),.m_ready(ready),
        .m_last(last),.overflow_cnt(overflow),.occupied_packets(occupied),.source_samples(samples));
    integer checked_packets=0,checked_beats=0,current_beat=0,max_occupied=0;
    integer max_early=0,max_late=0;reg stress=0,drain=0;
    reg [63:0] current_packet;reg [31:0] random_state=32'h47537821;
    reg stalled=0;reg [256:0] held;
    always @(negedge clk)begin
        random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        ready=drain&&(random_state[0]|random_state[2]|random_state[5]);
    end
    always @(posedge adc)if(!rst&&valid&&!adc_ready)$fatal(1,"ADC CDC overflow");
    always @(posedge clk)begin
        if(rst)begin checked_packets=0;checked_beats=0;current_beat=0;max_occupied=0;max_early=0;max_late=0;stalled=0;end
        else begin
            if(occupied>max_occupied)max_occupied=occupied;
            if(!stress&&checked_packets<1000&&occupied>max_early)max_early=occupied;
            if(!stress&&checked_packets>=1000&&occupied>max_late)max_late=occupied;
            if(stalled&&(!outvalid||{last,output_data}!==held))$fatal(1,"RX stalled output changed");
            stalled=outvalid&&!ready;held={last,output_data};
            if(outvalid&&ready)begin
                if(current_beat==0)begin
                    if(output_data[15:0]!=16'h4753||output_data[23:16]!=1||output_data[31:24]!=2||
                       output_data[63:48]!=2040||output_data[199:192]!=1||last)$fatal(1,"RX header");
                    current_packet=output_data[127:64];
                    if(output_data[191:128]!=current_packet*2040)$fatal(1,"RX timeline");
                    if(current_packet!=(stress&&checked_packets>=128?checked_packets+2:checked_packets))$fatal(1,"RX packet seq");
                    current_beat=1;
                end else begin
                    if(output_data!==(current_packet*255+current_beat-1))$fatal(1,"RX payload");
                    if(last!=(current_beat==255)||keep!=32'hffffffff)$fatal(1,"RX last/keep");
                    checked_beats=checked_beats+1;
                    if(last)begin current_beat=0;checked_packets=checked_packets+1;end
                    else current_beat=current_beat+1;
                end
            end
        end
    end
    task send_packets(input integer first,input integer count);
        begin for(integer p=first;p<first+count;p=p+1)for(integer b=0;b<255;b=b+1)begin
            @(negedge adc);valid=1;data=p*255+b;
        end
        @(negedge adc);valid=0;end
    endtask
    initial begin
        repeat(32)@(negedge adc);rst=0;repeat(32)@(negedge adc);drain=1;
        send_packets(0,2000);wait(checked_packets==2000);repeat(32)@(negedge adc);
        if(overflow||occupied||samples!=2000*2040||max_occupied>2||max_late>max_early)$fatal(1,"RX full rate accounting");
        $display("RX_FULL_RATE_TEST_PASS packets=2000 source_Msps=500 overflow=%0d samples=%0d occupancy_max=%0d early=%0d late=%0d",overflow,samples,max_occupied,max_early,max_late);
        rst=1;drain=0;stress=1;repeat(32)@(negedge adc);rst=0;repeat(32)@(negedge adc);
        send_packets(0,130);repeat(32)@(negedge adc);
        if(overflow!=2||occupied!=128)$fatal(1,"whole packet overflow count");
        drain=1;wait(checked_packets==128);send_packets(130,2);wait(checked_packets==130);
        repeat(32)@(negedge adc);
        if(samples!=132*2040||occupied!=0||overflow!=2)$fatal(1,"RX drop accounting");
        $display("RX_TEST_PASS stress_received=130 dropped_packets=2 random_backpressure=1 recovery=1");$finish;
    end
    initial begin #12000000;$fatal(1,"RX timeout packets=%0d",checked_packets);end
endmodule
