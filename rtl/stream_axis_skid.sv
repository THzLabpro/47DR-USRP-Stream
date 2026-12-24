`timescale 1ns/1ps
`default_nettype none
// Two-entry fully registered AXI-Stream slice. Both the forward payload and
// reverse ready indication are held in registers, and a full-rate stream can
// advance one beat per clock once the slice is flowing.
module stream_axis_skid #(
    parameter DATA_WIDTH = 256,
    parameter KEEP_WIDTH = DATA_WIDTH/8,
    parameter USER_WIDTH = 1
)(
    input wire clk,input wire rst,
    input wire [DATA_WIDTH-1:0] s_data,input wire [KEEP_WIDTH-1:0] s_keep,
    input wire s_valid,output reg s_ready=1'b1,input wire s_last,
    input wire [USER_WIDTH-1:0] s_user,
    output reg [DATA_WIDTH-1:0] m_data=0,output reg [KEEP_WIDTH-1:0] m_keep=0,
    output wire m_valid,input wire m_ready,output reg m_last=0,
    output reg [USER_WIDTH-1:0] m_user=0
);
    reg [DATA_WIDTH-1:0] skid_data=0;
    reg [KEEP_WIDTH-1:0] skid_keep=0;
    reg skid_last=0;
    reg [USER_WIDTH-1:0] skid_user=0;
    reg [1:0] count=0;
    wire pop=m_valid&&m_ready;
    wire push=s_valid&&s_ready;
    reg [1:0] next_count;

    assign m_valid=count!=0;

    always @* begin
        next_count=count;
        case({push,pop})
            2'b10:next_count=count+1'b1;
            2'b01:next_count=count-1'b1;
            default:next_count=count;
        endcase
    end

    always @(posedge clk)begin
        if(rst)begin
            count<=0;s_ready<=1'b1;
            m_data<=0;m_keep<=0;m_last<=0;m_user<=0;
            skid_data<=0;skid_keep<=0;skid_last<=0;skid_user<=0;
        end else begin
            count<=next_count;
            // Predict space from registered occupancy, so m_ready never
            // forms a combinational path back to s_ready.
            s_ready<=next_count!=2;
            case({push,pop})
                2'b10:begin
                    if(count==0)begin
                        m_data<=s_data;m_keep<=s_keep;m_last<=s_last;m_user<=s_user;
                    end else begin
                        skid_data<=s_data;skid_keep<=s_keep;skid_last<=s_last;skid_user<=s_user;
                    end
                end
                2'b01:begin
                    if(count==2)begin
                        m_data<=skid_data;m_keep<=skid_keep;m_last<=skid_last;m_user<=skid_user;
                    end
                end
                2'b11:begin
                    if(count==1)begin
                        m_data<=s_data;m_keep<=s_keep;m_last<=s_last;m_user<=s_user;
                    end else if(count==2)begin
                        m_data<=skid_data;m_keep<=skid_keep;m_last<=skid_last;m_user<=skid_user;
                        skid_data<=s_data;skid_keep<=s_keep;skid_last<=s_last;skid_user<=s_user;
                    end
                end
                default:begin end
            endcase
        end
    end
endmodule
`default_nettype wire
