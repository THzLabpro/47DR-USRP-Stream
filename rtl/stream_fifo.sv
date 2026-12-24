`timescale 1ns/1ps
`default_nettype none
module stream_fifo #(parameter WIDTH=257, parameter DEPTH=512)(
    input wire clk, input wire rst,
    input wire [WIDTH-1:0] s_data, input wire s_valid, output wire s_ready,
    output wire [WIDTH-1:0] m_data, output wire m_valid, input wire m_ready,
    output wire [$clog2(DEPTH+1):0] level
);
    localparam AW=$clog2(DEPTH);
    (* ram_style="block" *) reg [WIDTH-1:0] memory[0:DEPTH-1];
    reg [AW-1:0] wp=0,rp=0;
    reg [AW:0] count=0;
    reg [WIDTH-1:0] output_data;
    reg output_valid=0;
    wire push=s_valid&&s_ready;
    wire fetch=(count!=0)&&(!output_valid||m_ready);
    assign s_ready=count<DEPTH;
    assign m_data=output_data;
    assign m_valid=output_valid;
    assign level=count+output_valid;
    always @(posedge clk) begin
        if(rst)begin wp<=0;rp<=0;count<=0;output_valid<=0;end
        else begin
            if(push)begin memory[wp]<=s_data;wp<=wp+1'b1;end
            if(fetch)begin output_data<=memory[rp];rp<=rp+1'b1;end
            if(!output_valid||m_ready)output_valid<=fetch;
            case({push,fetch})
                2'b10:count<=count+1'b1;
                2'b01:count<=count-1'b1;
                default:count<=count;
            endcase
        end
    end
endmodule
`default_nettype wire
