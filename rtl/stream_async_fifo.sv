`timescale 1ns/1ps
`default_nettype none
// A shared reset is asserted asynchronously and released through XPM's reset
// machinery. Both clocks must remain running during reset and busy clearance.
module stream_async_fifo #(parameter WIDTH=256,parameter DEPTH=1024,parameter bit SYNC_RST=1'b0)(
    input wire rst,input wire s_clk,input wire [WIDTH-1:0] s_data,
    input wire s_valid,output wire s_ready,
    input wire m_clk,output wire [WIDTH-1:0] m_data,
    output wire m_valid,input wire m_ready,
    output wire [$clog2(DEPTH):0] m_level
);
    wire full,empty,write_busy,read_busy,write_reset;
    // XPM FIFO rst is synchronous to wr_clk. Synchronize the shared request
    // here instead of applying an Ethernet-domain reset directly to its FSM.
    generate if(SYNC_RST)begin:sync_reset
        assign write_reset=rst;
    end else begin:async_reset
        stream_reset_sync write_reset_i(.clk(s_clk),.arst(rst),.rst(write_reset));
    end endgenerate
    assign s_ready=!full&&!write_busy;
    assign m_valid=!empty&&!read_busy;
    xpm_fifo_async #(.FIFO_MEMORY_TYPE("block"),.FIFO_WRITE_DEPTH(DEPTH),
        .WRITE_DATA_WIDTH(WIDTH),.READ_DATA_WIDTH(WIDTH),.READ_MODE("fwft"),
        .FIFO_READ_LATENCY(0),.CDC_SYNC_STAGES(3),.DOUT_RESET_VALUE("0"),
        .ECC_MODE("no_ecc"),.USE_ADV_FEATURES("0400"),.SIM_ASSERT_CHK(1),
        .PROG_EMPTY_THRESH(10),.PROG_FULL_THRESH(DEPTH-10),
        .WR_DATA_COUNT_WIDTH($clog2(DEPTH)+1),.RD_DATA_COUNT_WIDTH($clog2(DEPTH)+1)) fifo_i(
        .rst(write_reset),.wr_clk(s_clk),.din(s_data),.wr_en(s_valid&&s_ready),
        .full(full),.wr_rst_busy(write_busy),.rd_clk(m_clk),.dout(m_data),
        .rd_en(m_valid&&m_ready),.empty(empty),.rd_rst_busy(read_busy),.rd_data_count(m_level),
        .sleep(1'b0),.injectsbiterr(1'b0),.injectdbiterr(1'b0));
endmodule
`default_nettype wire
