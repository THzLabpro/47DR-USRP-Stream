`timescale 1ns/1ps
module tb_stream_cdc;
    reg src_clk=0,dest_clk=0,rst=1;
    always #1.6 src_clk=~src_clk;
    always #3.713 dest_clk=~dest_clk;
    reg [31:0] count=0;wire [63:0] snapshot;
    always @(posedge src_clk)count<=count+1;
    stream_cdc_snapshot #(.WIDTH(64)) snap(.src_clk(src_clk),.src_data({~count,count}),
        .dest_clk(dest_clk),.dest_data(snapshot));
    integer snapshots=0;
    always @(posedge dest_clk)if(snapshot!=0)begin
        if(snapshot[63:32]!==~snapshot[31:0])$fatal(1,"torn CDC snapshot");
        snapshots<=snapshots+1;
    end
    reg [63:0] s_data=0;reg s_valid=0,m_ready=0;wire s_ready,m_valid;wire [63:0] m_data;
    stream_async_fifo #(.WIDTH(64),.DEPTH(32)) fifo(.rst(rst),
        .s_clk(src_clk),.s_data(s_data),.s_valid(s_valid),.s_ready(s_ready),
        .m_clk(dest_clk),.m_data(m_data),.m_valid(m_valid),.m_ready(m_ready));
    integer sent=0,received=0,epochs=0;reg [31:0] random_state=32'h476123ef;
    always @(negedge src_clk)begin
        random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        s_valid=!rst&&sent<1000&&(random_state[3]|random_state[4]);s_data=sent+epochs*10000;
    end
    always @(posedge src_clk)if(!rst&&s_valid&&s_ready)sent<=sent+1;
    always @(negedge dest_clk)m_ready=!rst&&(random_state[7]|random_state[8]);
    always @(posedge dest_clk)if(!rst&&m_valid&&m_ready)begin
        if(m_data!==received+epochs*10000)$fatal(1,"async FIFO mismatch got=%0d expected=%0d",m_data,received+epochs*10000);
        received<=received+1;
    end
    initial begin
        repeat(30)@(negedge src_clk);rst=0;
        wait(received==1000);repeat(20)@(negedge src_clk);
        rst=1;sent=0;received=0;epochs=1;
        repeat(30)@(negedge src_clk);rst=0;
        wait(received==1000);repeat(20)@(posedge dest_clk);
        if(snapshots<100)$fatal(1,"insufficient CDC snapshot checks");
        $display("CDC_TEST_PASS fifo_words=2000 reset_epochs=2 atomic_snapshots=%0d",snapshots);$finish;
    end
    initial begin #1000000;$fatal(1,"CDC timeout");end
endmodule
