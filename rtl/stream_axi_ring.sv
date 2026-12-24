`timescale 1ns/1ps
`default_nettype none
// One AXI writer and one AXI reader. AXI INCR bursts never cross 4 KiB or ring end.
// Input and output share the MIG UI clock. CDC belongs outside this module.
module stream_axi_ring #(
    parameter ADDR_WIDTH=31,parameter FIFO_DEPTH=1024,parameter BURST_BEATS=64,
    parameter MAX_OUTSTANDING=8,parameter FLUSH_CYCLES=64
)(
    input wire clk,input wire rst,input wire enable,input wire calibrated,
    input wire [ADDR_WIDTH:0] start_watermark_bytes,
    input wire [255:0] s_data,input wire s_valid,output wire s_ready,input wire s_last,
    output wire [255:0] m_data,output wire m_valid,input wire m_ready,
    output reg running=0,output wire idle,output reg [31:0] axi_error_cnt=0,
    output wire [ADDR_WIDTH:0] level_bytes,output wire [ADDR_WIDTH:0] free_bytes,
    output reg [63:0] consumed_samples=0,
    output wire [ADDR_WIDTH-1:0] axi_awaddr,output wire [7:0] axi_awlen,
    output wire [2:0] axi_awsize,output wire [1:0] axi_awburst,
    output wire axi_awvalid,input wire axi_awready,
    output wire [255:0] axi_wdata,output wire [31:0] axi_wstrb,
    output wire axi_wlast,output wire axi_wvalid,input wire axi_wready,
    input wire [1:0] axi_bresp,input wire axi_bvalid,output wire axi_bready,
    output wire [ADDR_WIDTH-1:0] axi_araddr,output wire [7:0] axi_arlen,
    output wire [2:0] axi_arsize,output wire [1:0] axi_arburst,
    output wire axi_arvalid,input wire axi_arready,
    input wire [255:0] axi_rdata,input wire [1:0] axi_rresp,
    input wire axi_rlast,input wire axi_rvalid,output wire axi_rready
);
    localparam [ADDR_WIDTH:0] CAPACITY={1'b1,{ADDR_WIDTH{1'b0}}};
    localparam READ_BURST_BEATS=(FIFO_DEPTH/MAX_OUTSTANDING<BURST_BEATS)?FIFO_DEPTH/MAX_OUTSTANDING:BURST_BEATS;
    localparam integer CAP_BEATS=(ADDR_WIDTH>=12)?128:(1<<(ADDR_WIDTH-5));
    localparam [7:0] BOUND_BEATS=CAP_BEATS[7:0];
    localparam [6:0] BOUND_MASK=CAP_BEATS[6:0]-7'd1;
    localparam [7:0] WBURST_U8=BURST_BEATS[7:0];
    localparam [7:0] RBURST_U8=READ_BURST_BEATS[7:0];
    localparam QW=$clog2(MAX_OUTSTANDING);
    localparam CW=$clog2(MAX_OUTSTANDING+1);
    localparam FW=$clog2(FIFO_DEPTH+1);
    // Ring accounting includes buffered, reserved, committed and read data.
    reg [ADDR_WIDTH:0] committed_bytes=0,read_reserved_bytes=0,retired_bytes=0;
    reg [ADDR_WIDTH:0] write_reserved_bytes=0,playable_bytes=0;
    reg [ADDR_WIDTH-5:0] occupied_beats=0,readable_beats_reg=0;
    reg [FW:0] unissued_beats=0,read_free_beats=FIFO_DEPTH;
    wire accept=s_valid&&s_ready,retire=m_valid&&m_ready;
    wire write_input_ready,write_valid,write_ready,read_input_ready;
    wire [255:0] write_data;
    wire [FW:0] write_level,read_level;
    assign level_bytes={occupied_beats,5'b0};
    assign free_bytes=CAPACITY-level_bytes;
    assign s_ready=enable&&calibrated&&!rst&&write_input_ready&&!occupied_beats[ADDR_WIDTH-5];
    stream_fifo #(.WIDTH(256),.DEPTH(FIFO_DEPTH)) write_fifo(
        .clk(clk),.rst(rst),.s_data(s_data),.s_valid(accept),.s_ready(write_input_ready),
        .m_data(write_data),.m_valid(write_valid),.m_ready(write_ready),.level(write_level));
    stream_fifo #(.WIDTH(256),.DEPTH(FIFO_DEPTH)) read_fifo(
        .clk(clk),.rst(rst),.s_data(axi_rdata),.s_valid(axi_rvalid&&axi_rready),.s_ready(read_input_ready),
        .m_data(m_data),.m_valid(m_valid),.m_ready(m_ready),.level(read_level));
    reg [7:0] write_lengths[0:MAX_OUTSTANDING-1],read_lengths[0:MAX_OUTSTANDING-1];
    reg [QW-1:0] wt=0,wh=0,bh=0,rt=0,rh=0;
    reg [CW-1:0] outstanding_w=0,pending_w=0,outstanding_r=0;
    reg [FW:0] inflight_read_beats=0;
    reg [7:0] windex=0,rindex=0,awlength=0,arlength=0;
    reg awpending=0,arpending=0;
    reg [ADDR_WIDTH-1:0] awaddress=0,araddress=0;
    reg [$clog2(FLUSH_CYCLES+1)-1:0] idle_cycles=0;
    wire awfire=axi_awvalid&&axi_awready,bfire=axi_bvalid&&axi_bready;
    wire wfire=axi_wvalid&&axi_wready,wfinish=wfire&&axi_wlast;
    wire arfire=axi_arvalid&&axi_arready,rfire=axi_rvalid&&axi_rready;
    wire rfinish=rfire&&(rindex==read_lengths[rh]-1);
    wire [11:0] w_addr_low=write_reserved_bytes[ADDR_WIDTH-1:0];
    wire [11:0] r_addr_low=read_reserved_bytes[ADDR_WIDTH-1:0];
    wire [7:0] w_to_bound=BOUND_BEATS-{1'b0,(w_addr_low[11:5]&BOUND_MASK)};
    wire [7:0] r_to_bound=BOUND_BEATS-{1'b0,(r_addr_low[11:5]&BOUND_MASK)};
    wire [7:0] wlimit=(w_to_bound<WBURST_U8)?w_to_bound:WBURST_U8;
    wire [7:0] rlimit=(r_to_bound<RBURST_U8)?r_to_bound:RBURST_U8;
    wire [7:0] unissued_sat=(unissued_beats>255)?8'hff:unissued_beats[7:0];
    wire [7:0] readable_sat=(readable_beats_reg>255)?8'hff:readable_beats_reg[7:0];
    wire [7:0] read_free_sat=(read_free_beats>255)?8'hff:read_free_beats[7:0];
    wire [7:0] wchosen=(unissued_sat<wlimit)?unissued_sat:wlimit;
    // Reserve space for all command slots even in small-FIFO test configurations.
    wire [7:0] rchosen=(readable_sat<rlimit)?readable_sat:rlimit;
    assign axi_awaddr=awaddress;assign axi_awlen=awlength-1'b1;
    assign axi_awsize=5;assign axi_awburst=1;assign axi_awvalid=awpending;
    assign axi_wdata=write_data;assign axi_wstrb=32'hffffffff;
    assign axi_wvalid=(pending_w!=0)&&write_valid;
    assign axi_wlast=windex==write_lengths[wh]-1;
    assign write_ready=(pending_w!=0)&&axi_wready;
    assign axi_bready=outstanding_w!=0;
    assign axi_araddr=araddress;assign axi_arlen=arlength-1'b1;
    assign axi_arsize=5;assign axi_arburst=1;assign axi_arvalid=arpending;
    assign axi_rready=(outstanding_r!=0)&&read_input_ready;
    // Read FIFO contents may remain after STOP. All accepted AXI work and every
    // accepted write word must finish before ownership can change.
    assign idle=!awpending&&!arpending&&(outstanding_w==0)&&(pending_w==0)&&
                (outstanding_r==0)&&(write_level==0)&&(unissued_beats==0);
    always @(posedge clk)begin
        if(rst)begin
            committed_bytes<=0;read_reserved_bytes<=0;retired_bytes<=0;write_reserved_bytes<=0;
            playable_bytes<=0;occupied_beats<=0;readable_beats_reg<=0;
            unissued_beats<=0;read_free_beats<=FIFO_DEPTH;
            consumed_samples<=0;running<=0;axi_error_cnt<=0;
            wt<=0;wh<=0;bh<=0;rt<=0;rh<=0;outstanding_w<=0;pending_w<=0;outstanding_r<=0;
            inflight_read_beats<=0;windex<=0;rindex<=0;awpending<=0;arpending<=0;
            awaddress<=0;araddress<=0;awlength<=0;arlength<=0;idle_cycles<=0;
        end else begin
            case({accept,retire})
                2'b10:occupied_beats<=occupied_beats+1'b1;
                2'b01:occupied_beats<=occupied_beats-1'b1;
                default:begin end
            endcase
            unissued_beats<=unissued_beats+accept-(awfire?awlength:8'd0);
            readable_beats_reg<=readable_beats_reg+(bfire?write_lengths[bh]:8'd0)-(arfire?arlength:8'd0);
            read_free_beats<=read_free_beats+retire-(arfire?arlength:8'd0);
            playable_bytes<=playable_bytes+(bfire?{write_lengths[bh],5'd0}:13'd0)-(retire?6'd32:6'd0);
            if(accept||unissued_beats==0)idle_cycles<=0;
            else if(idle_cycles<FLUSH_CYCLES)idle_cycles<=idle_cycles+1'b1;
            if(retire)begin retired_bytes<=retired_bytes+6'd32;consumed_samples<=consumed_samples+64'd8;end
            if(!enable)running<=0;
            else if(calibrated&&playable_bytes>=start_watermark_bytes)running<=1;
            if((bfire&&axi_bresp!=0)||(rfire&&(axi_rresp!=0||axi_rlast!=(rindex==read_lengths[rh]-1))))
                axi_error_cnt<=axi_error_cnt+(bfire&&axi_bresp!=0)+
                    (rfire&&(axi_rresp!=0||axi_rlast!=(rindex==read_lengths[rh]-1)));
            if(!awpending&&calibrated&&(outstanding_w<MAX_OUTSTANDING)&&(wchosen!=8'd0)&&
               ((unissued_sat>=wlimit)||(idle_cycles==FLUSH_CYCLES)||!enable))begin
                awpending<=1;awaddress<=write_reserved_bytes[ADDR_WIDTH-1:0];awlength<=wchosen;
            end
            if(awfire)begin
                awpending<=0;write_reserved_bytes<=write_reserved_bytes+{awlength,5'd0};
                write_lengths[wt]<=awlength;wt<=(wt==MAX_OUTSTANDING-1)?0:wt+1'b1;
            end
            outstanding_w<=outstanding_w+awfire-bfire;
            pending_w<=pending_w+awfire-wfinish;
            if(wfire)begin
                if(axi_wlast)begin windex<=0;wh<=(wh==MAX_OUTSTANDING-1)?0:wh+1'b1;end
                else windex<=windex+1'b1;
            end
            if(bfire)begin
                committed_bytes<=committed_bytes+{write_lengths[bh],5'd0};
                bh<=(bh==MAX_OUTSTANDING-1)?0:bh+1'b1;
            end
            if(!arpending&&enable&&running&&calibrated&&(rchosen!=8'd0)&&
               (outstanding_r<MAX_OUTSTANDING)&&
               ((readable_sat<=read_free_sat)||(rlimit<=read_free_sat)))begin
                arpending<=1;araddress<=read_reserved_bytes[ADDR_WIDTH-1:0];arlength<=rchosen;
            end
            if(arfire)begin
                arpending<=0;read_reserved_bytes<=read_reserved_bytes+{arlength,5'd0};
                read_lengths[rt]<=arlength;rt<=(rt==MAX_OUTSTANDING-1)?0:rt+1'b1;
            end
            outstanding_r<=outstanding_r+arfire-rfinish;
            inflight_read_beats<=inflight_read_beats+(arfire?arlength:8'd0)-rfire;
            if(rfire)begin
                if(rfinish)begin rindex<=0;rh<=(rh==MAX_OUTSTANDING-1)?0:rh+1'b1;end
                else rindex<=rindex+1'b1;
            end
        end
    end
endmodule
`default_nettype wire
