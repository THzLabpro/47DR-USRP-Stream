`timescale 1ns/1ps
`default_nettype none
// Non-destructive mode changes require idle. Address-derived words repeat on
// physical wrap. Read-only verification therefore follows a full write pass.
module stream_ddr_bist #(parameter ADDR_WIDTH=31,parameter WINDOW_CYCLES=300000000,
    parameter BURST_BEATS=128,parameter MAX_OUTSTANDING=8,parameter READ_OFFSET_BYTES=65536)(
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
    localparam QW=$clog2(MAX_OUTSTANDING),CW=$clog2(MAX_OUTSTANDING+1);
    localparam [63:0] CAPACITY=64'd1<<ADDR_WIDTH;
    localparam integer CAP_BEATS=(ADDR_WIDTH>=12)?128:(1<<(ADDR_WIDTH-5));
    localparam [7:0] BOUND_BEATS=CAP_BEATS[7:0];
    localparam [6:0] BOUND_MASK=CAP_BEATS[6:0]-7'd1;
    localparam [7:0] BURST_U8=BURST_BEATS[7:0];
    reg [63:0] issued_write=0,committed=0,reserved=0;
    reg [63:0] unread_span_bytes=0,committed_lead_bytes=0;
    reg [ADDR_WIDTH-1:0] write_address=0,read_address=0;
    reg [7:0] wlens[0:MAX_OUTSTANDING-1],rlens[0:MAX_OUTSTANDING-1];
    reg [QW-1:0] wt=0,wh=0,bh=0,rt=0,rh=0;
    reg [CW-1:0] outstanding_w=0,pending_w=0,outstanding_r=0;
    reg [7:0] wi=0,ri=0,awlength=0,arlength=0;
    reg awpending=0,arpending=0;
    reg [ADDR_WIDTH-1:0] awaddress=0,araddress=0;
    reg [31:0] window_count=0;
    reg [63:0] old_written=0,old_read=0;
    wire [7:0] w_to_bound=BOUND_BEATS-{1'b0,(issued_write[11:5]&BOUND_MASK)};
    wire [7:0] r_to_bound=BOUND_BEATS-{1'b0,(reserved[11:5]&BOUND_MASK)};
    wire [7:0] wchosen=(w_to_bound<BURST_U8)?w_to_bound:BURST_U8;
    wire [7:0] rchosen=(r_to_bound<BURST_U8)?r_to_bound:BURST_U8;
    wire [63:0] r_need_lead=64'(READ_OFFSET_BYTES)+{51'd0,rchosen,5'd0};
    assign axi_awaddr=awaddress;assign axi_awlen=awlength-1'b1;
    assign axi_awsize=5;assign axi_awburst=1;assign axi_awvalid=awpending;
    assign axi_wstrb=32'hffffffff;assign axi_wlast=wi==wlens[wh]-1;
    assign axi_wvalid=pending_w!=0;assign axi_bready=outstanding_w!=0;
    assign axi_araddr=araddress;assign axi_arlen=arlength-1'b1;
    assign axi_arsize=5;assign axi_arburst=1;assign axi_arvalid=arpending;
    assign axi_rready=outstanding_r!=0;
    wire [63:0] write_word={1'b0,write_address}>>3;
    wire [63:0] read_word={1'b0,read_address}>>3;
    assign axi_wdata={write_word+64'd3,write_word+64'd2,write_word+64'd1,write_word};
    wire awfire=axi_awvalid&&axi_awready,bfire=axi_bvalid&&axi_bready;
    wire wfire=axi_wvalid&&axi_wready,wfinish=wfire&&axi_wlast;
    wire arfire=axi_arvalid&&axi_arready,rfire=axi_rvalid&&axi_rready;
    wire rfinish=rfire&&(ri==rlens[rh]-1);
    wire b_fault=bfire&&axi_bresp!=0;
    wire r_fault=rfire&&(axi_rresp!=0||axi_rlast!=(ri==rlens[rh]-1));
    reg [255:0] compare_data=0,compare_expected=0;
    reg [1:0] compare_valid=0;
    reg [3:0] compare_segments=0;
    // MIG -> input registers -> four 64-bit comparisons -> event counter.
    genvar segment;
    generate for(segment=0;segment<4;segment=segment+1)begin:compare_pipe
        always @(posedge clk)compare_segments[segment]<=
            compare_data[segment*64+:64]!==compare_expected[segment*64+:64];
    end endgenerate
    assign idle=!awpending&&!arpending&&(outstanding_w==0)&&(pending_w==0)&&
                (outstanding_r==0)&&(compare_valid==0);
    always @(posedge clk)begin
        if(rst||(clear&&idle&&!enable))begin
            issued_write<=0;committed<=0;reserved<=0;
            unread_span_bytes<=0;committed_lead_bytes<=0;
            write_address<=0;read_address<=0;
            wt<=0;wh<=0;bh<=0;rt<=0;rh<=0;outstanding_w<=0;pending_w<=0;outstanding_r<=0;
            wi<=0;ri<=0;awpending<=0;arpending<=0;awaddress<=0;araddress<=0;awlength<=0;arlength<=0;
            written_bytes<=0;read_bytes<=0;cycles<=0;window_written_bytes<=0;window_read_bytes<=0;
            compare_errors<=0;axi_errors<=0;window_count<=0;old_written<=0;old_read<=0;compare_valid<=0;
        end else begin
            compare_valid<={compare_valid[0],rfire};
            unread_span_bytes<=unread_span_bytes+(awfire?{51'd0,awlength,5'd0}:64'd0)-(rfire?64'd32:64'd0);
            committed_lead_bytes<=committed_lead_bytes+(bfire?{51'd0,wlens[bh],5'd0}:64'd0)-(arfire?{51'd0,arlength,5'd0}:64'd0);
            if(rfire)begin
                compare_data<=axi_rdata;
                compare_expected<={read_word+64'd3,read_word+64'd2,read_word+64'd1,read_word};
            end
            if(compare_valid[1]&&(|compare_segments))compare_errors<=compare_errors+1'b1;
            if(b_fault||r_fault)axi_errors<=axi_errors+b_fault+r_fault;
            if(enable)begin
                cycles<=cycles+1'b1;
                if(window_count==WINDOW_CYCLES-1)begin
                    window_count<=0;window_written_bytes<=written_bytes-old_written;window_read_bytes<=read_bytes-old_read;
                    old_written<=written_bytes;old_read<=read_bytes;
                end else window_count<=window_count+1'b1;
            end
            if(!awpending&&enable&&calibrated&&mode[0]&&(outstanding_w<MAX_OUTSTANDING)&&
               (mode!=2'd3||unread_span_bytes+{51'd0,wchosen,5'd0}<=CAPACITY))begin
                awpending<=1;awaddress<=issued_write[ADDR_WIDTH-1:0];awlength<=wchosen;
            end
            if(awfire)begin
                awpending<=0;issued_write<=issued_write+{51'd0,awlength,5'd0};
                wlens[wt]<=awlength;wt<=(wt==MAX_OUTSTANDING-1)?0:wt+1'b1;
            end
            outstanding_w<=outstanding_w+awfire-bfire;
            pending_w<=pending_w+awfire-wfinish;
            if(wfire)begin
                written_bytes<=written_bytes+64'd32;write_address<=write_address+32;
                if(wfinish)begin wi<=0;wh<=(wh==MAX_OUTSTANDING-1)?0:wh+1'b1;end
                else wi<=wi+1'b1;
            end
            if(bfire)begin committed<=committed+{51'd0,wlens[bh],5'd0};bh<=(bh==MAX_OUTSTANDING-1)?0:bh+1'b1;end
            // Keep a committed lead window throughout duplex operation.
            if(!arpending&&enable&&calibrated&&mode[1]&&(outstanding_r<MAX_OUTSTANDING)&&
               (mode!=2'd3||committed_lead_bytes>=r_need_lead))begin
                arpending<=1;araddress<=reserved[ADDR_WIDTH-1:0];arlength<=rchosen;
            end
            if(arfire)begin
                arpending<=0;reserved<=reserved+{51'd0,arlength,5'd0};
                rlens[rt]<=arlength;rt<=(rt==MAX_OUTSTANDING-1)?0:rt+1'b1;
            end
            outstanding_r<=outstanding_r+arfire-rfinish;
            if(rfire)begin
                read_bytes<=read_bytes+64'd32;read_address<=read_address+32;
                if(rfinish)begin ri<=0;rh<=(rh==MAX_OUTSTANDING-1)?0:rh+1'b1;end
                else ri<=ri+1'b1;
            end
        end
    end
endmodule
`default_nettype wire
