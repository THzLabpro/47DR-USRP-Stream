`timescale 1ns/1ps
module tb_stream_rate_chain;
    reg clk=0;always #2 clk=~clk;
    reg rst=1;reg [1:0] mode=0;
    reg [255:0] data=0;reg valid=0;wire ready;
    wire [255:0] output_data;wire output_valid;reg output_ready=0;
    stream_rate_chain #(.INTERPOLATE(1)) dut(.clk(clk),.rst(rst),.mode(mode),
        .s_data(data),.s_valid(valid),.s_ready(ready),.m_data(output_data),
        .m_valid(output_valid),.m_ready(output_ready));
    reg [31:0] random_state=32'h93184753;
    integer received=0,sent=0,selected,expected_count=0;
    reg [255:0] held;reg was_stalled=0;
    always @(posedge clk)begin
        random_state<={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        if(rst)begin received<=0;was_stalled<=0;end
        else begin
            if(was_stalled&&(!output_valid||output_data!==held))$fatal(1,"rate chain changed under stall");
            was_stalled<=output_valid&&!output_ready;held<=output_data;
            if(output_valid&&output_ready)received<=received+1;
        end
    end
    always @(negedge clk)output_ready=random_state[3]|random_state[4];
    initial begin
        for(selected=0;selected<4;selected=selected+1)begin
            rst=1;valid=0;mode=selected;repeat(4)@(negedge clk);rst=0;
            for(sent=0;sent<32;sent=sent+1)begin
                repeat(random_state[6:5])@(negedge clk);
                data={8{32'h10002000}};valid=1;
                @(posedge clk);while(!ready)@(posedge clk);
                @(negedge clk);valid=0;
            end
            expected_count=32*(1<<selected);wait(received==expected_count);
            repeat(5)@(negedge clk);
            if(received!=expected_count)$fatal(1,"rate chain point count mode=%0d",selected);
        end
        $display("RATE_CHAIN_TEST_PASS modes=4 interpolation_factors=1_2_4_8 backpressure=1");$finish;
    end
    initial begin #500000;$fatal(1,"rate chain timeout mode=%0d count=%0d",mode,received);end
endmodule
