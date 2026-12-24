`timescale 1ns/1ps
`default_nettype none
// Non-destructive mode changes require idle. Address-derived words repeat on
// physical wrap. Read-only verification therefore follows a full write pass.
module stream_ddr_bist #(parameter ADDR_WIDTH=31,parameter WINDOW_CYCLES=300000000)(
    input wire clk,input wire rst,input wire enable,input wire clear,input wire calibrated,input wire [1:0] mode,
    output wire idle,output reg [63:0] written_bytes=0,read_bytes=0,cycles=0,
    output reg [63:0] window_written_bytes=0,window_read_bytes=0,
    output reg [31:0] compare_errors=0,axi_errors=0,
    output wire [ADDR_WIDTH-1:0] axi_awaddr,output wire [7:0] axi_awlen,
    output wire [2:0] axi_awsize,output wire [1:0] axi_awburst,
    output wire axi_awvalid,input wire axi_awready,
    output wire [255:0] axi_wdata,output wire [31:0] axi_wstrb,
    output wire axi_wlast,axi_wvalid,input wire axi_wready,
    input wire [1:0] axi_bresp,input wire axi_bvalid,output wire axi_bready,
    output wire [ADDR_WIDTH-1:0] axi_araddr,output wire [7:0] axi_arlen,
    output wire [2:0] axi_arsize,output wire [1:0] axi_arburst,
    output wire axi_arvalid,input wire axi_arready,
    input wire [255:0] axi_rdata,input wire [1:0] axi_rresp,
    input wire axi_rlast,axi_rvalid,output wire axi_rready
);
    reg [1:0] ws=0,rs=0;reg [3:0] wi=0,ri=0;
    reg [ADDR_WIDTH-1:0] write_address=0,read_address=0;
    reg [63:0] committed=0,reserved=0;
    reg [31:0] window_count=0;reg [63:0] old_written=0,old_read=0;
    localparam [63:0] CAPACITY=64'd1<<ADDR_WIDTH;
    assign idle=ws==0&&rs==0;
    assign axi_awaddr=write_address;assign axi_awlen=15;assign axi_awsize=5;assign axi_awburst=1;
    assign axi_awvalid=ws==1;assign axi_wstrb=32'hffffffff;assign axi_wlast=wi==15;
    assign axi_wvalid=ws==2;assign axi_bready=ws==3;
    assign axi_araddr=read_address;assign axi_arlen=15;assign axi_arsize=5;assign axi_arburst=1;
    assign axi_arvalid=rs==1;assign axi_rready=rs==2;
    wire [63:0] write_word=(write_address+{wi,5'b00000})>>3;
    wire [63:0] read_word=(read_address+{ri,5'b00000})>>3;
    assign axi_wdata={write_word+64'd3,write_word+64'd2,write_word+64'd1,write_word};
    wire compare_fault=axi_rvalid&&axi_rready&&axi_rdata!=={read_word+64'd3,read_word+64'd2,read_word+64'd1,read_word};
    wire b_fault=axi_bvalid&&axi_bready&&axi_bresp!=0;
    wire r_fault=axi_rvalid&&axi_rready&&(axi_rresp!=0||axi_rlast!=(ri==15));
    always @(posedge clk)begin
        if(rst||(clear&&idle&&!enable))begin
            ws<=0;rs<=0;wi<=0;ri<=0;write_address<=0;read_address<=0;committed<=0;reserved<=0;
            written_bytes<=0;read_bytes<=0;cycles<=0;window_written_bytes<=0;window_read_bytes<=0;
            compare_errors<=0;axi_errors<=0;window_count<=0;old_written<=0;old_read<=0;
        end else begin
            if(enable)cycles<=cycles+1'b1;
            if(compare_fault)compare_errors<=compare_errors+1'b1;
            if(b_fault||r_fault)axi_errors<=axi_errors+b_fault+r_fault;
            if(enable)begin
                if(window_count==WINDOW_CYCLES-1)begin
                    window_count<=0;window_written_bytes<=written_bytes-old_written;window_read_bytes<=read_bytes-old_read;
                    old_written<=written_bytes;old_read<=read_bytes;
                end else window_count<=window_count+1'b1;
            end
            case(ws)
                0:if(enable&&calibrated&&mode[0]&&(mode!=3||committed-read_bytes<=CAPACITY-512))begin wi<=0;ws<=1;end
                1:if(axi_awready)ws<=2;
                2:if(axi_wready)begin
                    written_bytes<=written_bytes+32;wi<=wi+1'b1;
                    if(wi==15)ws<=3;
                end
                3:if(axi_bvalid)begin write_address<=write_address+512;committed<=committed+512;ws<=0;end
            endcase
            case(rs)
                0:if(enable&&calibrated&&mode[1]&&(mode!=3||committed-reserved>=512))begin ri<=0;rs<=1;end
                1:if(axi_arready)begin rs<=2;reserved<=reserved+512;end
                2:if(axi_rvalid)begin
                    read_bytes<=read_bytes+32;ri<=ri+1'b1;
                    if(axi_rlast||ri==15)begin read_address<=read_address+512;rs<=0;end
                end
            endcase
        end
    end
endmodule
`default_nettype wire
