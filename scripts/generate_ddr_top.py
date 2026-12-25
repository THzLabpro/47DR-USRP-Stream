"""Generate component self-test wiring and pin constraints from vendor outputs/UCF.

This build is a DDR component test. It contains no network or RFDC integration.
"""
import argparse
import os
import pathlib
import re
ROOT = pathlib.Path(__file__).resolve().parents[1]
_parser = argparse.ArgumentParser(description=__doc__)
_parser.add_argument(
    '--ucf',
    type=pathlib.Path,
    default=pathlib.Path(os.environ['ZU47DR_UCF']) if os.environ.get('ZU47DR_UCF')
    else ROOT.parents[2] / '47DR_reference/硬件资料/原理图/XCZU47DR/XCZU47DR-2FFVE1156I.ucf',
)
UCF = _parser.parse_args().ucf
if not UCF.is_file():
    raise FileNotFoundError(f'Board UCF not found at {UCF}. Pass --ucf or set ZU47DR_UCF.')
veo = ROOT/'build/ip_probe/ip_probe.gen/sources_1/ip/pl_ddr4/pl_ddr4.veo'
entries = re.findall(r'\.(\w+)\([^)]*\),?\s*//\s*(input|output|inout) wire\s*(\[[^]]+\])?', veo.read_text())
if len(entries) != 60:
    raise RuntimeError(f'Unexpected DDR template interface {len(entries)} ports')
pins = dict(re.findall(r'NET\s+"([^"]+)"\s+LOC\s*=\s*"([^"]+)"', UCF.read_text()))
physical = {'c0_sys_clk_p':'PL_DDR4_CLK_P', 'c0_sys_clk_n':'PL_DDR4_CLK_N',
            'c0_ddr4_reset_n':'PL_DDR4_RESET_B', 'c0_ddr4_act_n':'PL_DDR4_ACT_B'}
for prefix, board, count in [('c0_ddr4_dq','PL_DDR4_DQ',32), ('c0_ddr4_dm_dbi_n','PL_DDR4_DM',4),
                              ('c0_ddr4_dqs_c','PL_DDR4_DQS',4),('c0_ddr4_dqs_t','PL_DDR4_DQS',4),
                              ('c0_ddr4_ba','PL_DDR4_BA',2)]:
    for i in range(count):
        suffix = '_B' if 'dm_' in prefix else '_C' if prefix.endswith('dqs_c') else '_T' if prefix.endswith('dqs_t') else ''
        physical[f'{prefix}[{i}]'] = f'{board}{i}{suffix}'
for i in range(17):
    physical[f'c0_ddr4_adr[{i}]'] = f'PL_DDR4_A{i}' if i<14 else ['PL_DDR4_WE_B','PL_DDR4_CAS_B','PL_DDR4_RAS_B'][i-14]
for p,b in [('cke','CKE'),('cs_n','CS_B'),('odt','ODT'),('bg','BG0'),('ck_c','CK0_C'),('ck_t','CK0_T')]:
    physical[f'c0_ddr4_{p}[0]']=f'PL_DDR4_{b}'
ports, wires, connections = [], [], []
for name, direction, width in entries:
    exposed = name in ('c0_sys_clk_p','c0_sys_clk_n') or (name.startswith('c0_ddr4_') and not any(x in name for x in ('ui_clk','aresetn','s_axi')))
    if exposed:
        ports.append(f'    {direction} wire {width} {name}')
        connection = name
    elif name=='sys_rst': connection='power_on_reset'
    elif name=='c0_ddr4_aresetn': connection='!c0_ddr4_ui_clk_sync_rst'
    elif direction=='input' and name.endswith(('awid','arid','awlock','arlock','awcache','arcache','awprot','arprot','awqos','arqos')):
        connection="'0"
    else:
        wires.append(f'    wire {width} {name};')
        connection=name
    connections.append(f'        .{name}({connection})')
top = '`timescale 1ns/1ps\n`default_nettype none\nmodule ddr_bandwidth_top(\n'
top += ',\n'.join(ports+['    input wire pl_clk_p,input wire pl_clk_n','    output wire [1:0] led'])+'\n);\n'
top += '\n'.join(wires)+'\n'
top += '''    wire reference_clock;
    IBUFDS reset_clock_buffer(.I(pl_clk_p),.IB(pl_clk_n),.O(reference_clock));
    reg [9:0] reset_counter=0;
    wire power_on_reset=!reset_counter[9];
    always @(posedge reference_clock)if(!reset_counter[9])reset_counter<=reset_counter+1'b1;
    wire clk=c0_ddr4_ui_clk;
    wire rst=c0_ddr4_ui_clk_sync_rst;
    wire [255:0] input_data,output_data;
    wire input_ready,output_valid,running;
    (* mark_debug="true" *) wire [31:0] axi_error_count;
    (* mark_debug="true" *) wire [31:0] level_bytes,free_bytes;
    (* mark_debug="true" *) wire [63:0] consumed_samples;
    (* mark_debug="true" *) reg [31:0] compare_error_count=0;
    (* mark_debug="true" *) reg [63:0] written_bytes=0,read_bytes=0;
    (* mark_debug="true" *) reg [63:0] window_written_bytes=0,window_read_bytes=0;
    reg [63:0] source_word=0,expected_word=0;
    reg [63:0] previous_written=0,previous_read=0;
    reg [28:0] window_cycles=0;
    reg [7:0] packet_beat=0;
    genvar lane;
    generate for(lane=0;lane<4;lane=lane+1)begin
        assign input_data[lane*64+:64]=source_word+lane;
    end endgenerate
    wire accept=c0_init_calib_complete&&input_ready;
    always @(posedge clk)begin
        if(rst)begin source_word<=0;expected_word<=0;written_bytes<=0;read_bytes<=0;
            compare_error_count<=0;packet_beat<=0;window_cycles<=0;previous_written<=0;previous_read<=0;
            window_written_bytes<=0;window_read_bytes<=0;end
        else begin
            if(accept)begin source_word<=source_word+4;written_bytes<=written_bytes+32;
                packet_beat<=(packet_beat==254)?0:packet_beat+1'b1;end
            if(output_valid)begin
                expected_word<=expected_word+4;read_bytes<=read_bytes+32;
                if(output_data!=={expected_word+64'd3,expected_word+64'd2,expected_word+64'd1,expected_word})
                    compare_error_count<=compare_error_count+1'b1;
            end
            if(window_cycles==299999999)begin
                window_cycles<=0;window_written_bytes<=written_bytes-previous_written;
                window_read_bytes<=read_bytes-previous_read;previous_written<=written_bytes;previous_read<=read_bytes;
            end else window_cycles<=window_cycles+1'b1;
        end
    end
    assign led={compare_error_count!=0||axi_error_count!=0,c0_init_calib_complete};
    stream_axi_ring #(.ADDR_WIDTH(31)) ring_i(
        .clk(clk),.rst(rst),.enable(1'b1),.calibrated(c0_init_calib_complete),
        .start_watermark_bytes(32'd67108864),.s_data(input_data),.s_valid(c0_init_calib_complete),
        .s_ready(input_ready),.s_last(packet_beat==254),.m_data(output_data),.m_valid(output_valid),
        .m_ready(1'b1),.running(running),.axi_error_cnt(axi_error_count),
        .level_bytes(level_bytes),.free_bytes(free_bytes),.consumed_samples(consumed_samples),
'''
ring_signals = 'awaddr awlen awsize awburst awvalid awready wdata wstrb wlast wvalid wready bresp bvalid bready araddr arlen arsize arburst arvalid arready rdata rresp rlast rvalid rready'.split()
top += ',\n'.join(f'        .axi_{s}(c0_ddr4_s_axi_{s})' for s in ring_signals)+'\n    );\n'
top += '    pl_ddr4 memory_i(\n'+',\n'.join(connections)+'\n    );\nendmodule\n`default_nettype wire\n'
(ROOT/'rtl/ddr_bandwidth_top.sv').write_text(top, encoding='utf-8')
xdc = ['# Derived from the supplied V2.1 UCF. A14/15/16 carry WE/CAS/RAS.',
       'set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]']
for port, board in physical.items():
    if board not in pins: raise RuntimeError(f'Missing board pin {board}')
    xdc.append(f'set_property PACKAGE_PIN {pins[board]} [get_ports {{{port}}}]')
    if port.startswith('c0_sys_clk'):
        xdc.append(f'set_property IOSTANDARD LVDS [get_ports {{{port}}}]')
xdc += ['set_property PACKAGE_PIN E12 [get_ports pl_clk_p]',
        'set_property PACKAGE_PIN D12 [get_ports pl_clk_n]',
        'set_property IOSTANDARD LVPECL [get_ports {pl_clk_p pl_clk_n}]',
        'create_clock -name pl_clk -period 5.000 [get_ports pl_clk_p]',
        'set_property PACKAGE_PIN B12 [get_ports {led[0]}]',
        'set_property PACKAGE_PIN A12 [get_ports {led[1]}]',
        'set_property IOSTANDARD LVCMOS18 [get_ports {led[*]}]']
(ROOT/'constraints/ddr_board.xdc').write_text('\n'.join(xdc)+'\n', encoding='utf-8')
print(f'DDR_COMPONENT_GENERATED ports={len(entries)} board_signals={len(physical)}')
