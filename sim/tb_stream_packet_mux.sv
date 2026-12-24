`timescale 1ns/1ps
module tb_stream_packet_mux;
    reg clk=0,rst=1,ready=0;always #2 clk=~clk;
    reg [31:0] a=0,b=0;wire ar,br;
    wire [255:0] data;wire [31:0] keep;wire valid,last,error;
    stream_packet_mux dut(.clk(clk),.rst(rst),
        .a_data({224'd0,a}),.a_keep(32'hffffffff),.a_valid(a<60),.a_ready(ar),.a_last(a%3==2),.a_error(1'b0),
        .b_data({192'd0,32'd1,b}),.b_keep(32'hffffffff),.b_valid(b<40),.b_ready(br),.b_last(b%2==1),.b_error(1'b0),
        .m_data(data),.m_keep(keep),.m_valid(valid),.m_ready(ready),.m_last(last),.m_error(error));
    reg [31:0] random_state=32'hc0000047;
    always @(negedge clk)begin
        random_state={random_state[30:0],random_state[31]^random_state[21]^random_state[1]^random_state[0]};
        ready=random_state[0];
    end
    reg held=0;reg [255:0] held_data;reg held_last;
    integer active_source=-1,previous_source=-1,packets=0,consecutive=0,ac=0,bc=0;
    always @(posedge clk)if(!rst)begin
        if(held&&(!valid||data!==held_data||last!==held_last))$fatal(1,"mux changed during stall");
        held<=valid&&!ready;held_data<=data;held_last<=last;
        if(a<60&&ar)a<=a+1;if(b<40&&br)b<=b+1;
        if(valid&&ready)begin
            if(keep!=32'hffffffff||error)$fatal(1,"mux sideband");
            if(active_source>=0&&active_source!=data[32])$fatal(1,"mux interleaved packet");
            if(data[32])begin
                if(data[31:0]!=bc||last!=(bc%2==1))$fatal(1,"mux B order");bc=bc+1;
            end else begin
                if(data[31:0]!=ac||last!=(ac%3==2))$fatal(1,"mux A order");ac=ac+1;
            end
            active_source=data[32];
            if(last)begin
                if(previous_source==active_source&&ac<60&&bc<40)$fatal(1,"mux arbitration fairness");
                previous_source=active_source;active_source=-1;packets=packets+1;
            end
        end
    end
    initial begin
        repeat(5)@(negedge clk);rst=0;
        wait(packets==40);repeat(3)@(negedge clk);
        if(ac!=60||bc!=40)$fatal(1,"mux totals");
        $display("PACKET_MUX_TEST_PASS packets=40 beats=100 stall_stability=1 no_interleaving=1 fairness=1");$finish;
    end
    initial begin #10000;$fatal(1,"mux timeout");end
endmodule
