`timescale 1ns/1ps
`default_nettype none
// Two unconditionally clocked BRAM read registers feed an elastic prefetch
// queue. RAM read enable is constant, and level includes every pipeline word.
module stream_fifo #(parameter WIDTH=257,parameter DEPTH=512)(
    input wire clk,input wire rst,
    input wire [WIDTH-1:0] s_data,input wire s_valid,output wire s_ready,
    output wire [WIDTH-1:0] m_data,output wire m_valid,input wire m_ready,
    output wire [$clog2(DEPTH+1):0] level
);
    localparam AW=$clog2(DEPTH);
    (* ram_style="block" *) reg [WIDTH-1:0] memory[0:DEPTH-1];
    (* ram_style="distributed" *) reg [WIDTH-1:0] queue[0:7];
    reg [WIDTH-1:0] ram_read,ram_output;
    reg [AW-1:0] wp=0,rp=0;
    reg [AW:0] count=0,unread=0;
    reg [2:0] qp=0,qr=0;
    reg [3:0] queued=0;
    reg [1:0] pending=0;
    wire push=s_valid&&s_ready,pop=m_valid&&m_ready;
    wire issue=!rst&&(unread!=0)&&(queued+pending[0]+pending[1]<8);
    assign s_ready=!rst&&(count<DEPTH);
    assign m_data=queue[qr];assign m_valid=!rst&&(queued!=0);
    assign level=count;
    // Keep resets and conditional enables out of the memory output registers.
    always @(posedge clk)begin
        if(push)memory[wp]<=s_data;
        ram_read<=memory[rp];
        ram_output<=ram_read;
    end
    always @(posedge clk)begin
        if(rst)begin wp<=0;rp<=0;count<=0;unread<=0;qp<=0;qr<=0;queued<=0;pending<=0;end
        else begin
            if(push)wp<=wp==DEPTH-1?0:wp+1'b1;
            if(issue)rp<=rp==DEPTH-1?0:rp+1'b1;
            pending<={pending[0],issue};
            count<=count+push-pop;
            unread<=unread+push-issue;
            if(pending[1])begin queue[qp]<=ram_output;qp<=qp+1'b1;end
            if(pop)qr<=qr+1'b1;
            queued<=queued+pending[1]-pop;
        end
    end
endmodule
`default_nettype wire
