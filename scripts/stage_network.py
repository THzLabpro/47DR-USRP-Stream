"""Stage only the Ethernet source dependencies in this independent project."""
from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT.parent / 'rf_awg_eth_v1' / 'rtl' / 'eth'
DEST = ROOT / 'rtl' / 'eth'
TOP = ['awg_eth_core.v', 'awg_udp_port.v', 'awg_eth_bridge.sv', 'awg_eth_frame_pad.v']
V3 = ['arp.v', 'ip_complete_64.v', 'udp_complete_64.v', 'udp_64.v',
      'udp_ip_rx_64.v', 'udp_ip_tx_64.v', 'udp_checksum_gen_64.v',
      'axis64_to_axis256.v', 'axis256_to_axis64.v', 'optical_port2_exdes.v']


def replace_once(text, old, new):
    assert text.count(old) == 1, repr(old)
    return text.replace(old, new)


def add_wide_path(text):
    ports = '''input wire wide_enable,input wire clear_peer,
    output wire wide_rx_hdr_valid,input wire wide_rx_hdr_ready,
    output wire [31:0] wide_rx_src_ip,output wire [15:0] wide_rx_src_port,wide_rx_length,
    output wire [255:0] wide_rx_payload_tdata,output wire [31:0] wide_rx_payload_tkeep,
    output wire wide_rx_payload_tvalid,input wire wide_rx_payload_tready,
    output wire wide_rx_payload_tlast,wide_rx_payload_tuser,
    output wire [31:0] wide_malformed_cnt,output wire [31:0] mac_rx_overflow_cnt,
    output wire rx_link_loss,
    input wire wide_tx_hdr_valid,output wire wide_tx_hdr_ready,
    input wire [31:0] wide_tx_dst_ip,input wire [15:0] wide_tx_dst_port,wide_tx_length,
    input wire [255:0] wide_tx_payload_tdata,input wire [31:0] wide_tx_payload_tkeep,
    input wire wide_tx_payload_tvalid,output wire wide_tx_payload_tready,
    input wire wide_tx_payload_tlast,wide_tx_payload_tuser,
    '''
    text = replace_once(text, 'input wire static_arp_enable,', ports+'input wire static_arp_enable,')
    start = text.index('    awg_udp_port #(')
    end = text.index('    axis_fifo #(', start)
    stack = text[start:end]
    for name in ['data', 'keep', 'valid', 'ready', 'last', 'user']:
        stack = stack.replace('rx_fifo_t'+name, 'legacy_rx_t'+name)
        stack = stack.replace('port_tx_t'+name, 'legacy_tx_t'+name)
    declarations = '''    wire [255:0] legacy_rx_tdata,legacy_tx_tdata,fast_tx_tdata;
    wire [31:0] legacy_rx_tkeep,legacy_tx_tkeep,fast_tx_tkeep;
    wire legacy_rx_tvalid,legacy_rx_tready,legacy_rx_tlast,legacy_rx_tuser;
    wire legacy_tx_tvalid,legacy_tx_tready,legacy_tx_tlast,legacy_tx_tuser;
    wire fast_tx_tvalid,fast_tx_tready,fast_tx_tlast,fast_tx_tuser;
    wire peer_valid;wire [31:0] peer_ip;wire [47:0] peer_mac;
    stream_mac_udp256_rx #(.LOCAL_MAC(LOCAL_MAC),.LOCAL_IP(LOCAL_IP)) wide_rx_i(
        .clk(clk_eth),.rst(rst_eth),.clear_peer(clear_peer),.fast_enable(wide_enable),
        .s_data(rx_fifo_tdata),.s_keep(rx_fifo_tkeep),.s_valid(rx_fifo_tvalid),
        .s_ready(rx_fifo_tready),.s_last(rx_fifo_tlast),.s_error(rx_fifo_tuser),
        .legacy_data(legacy_rx_tdata),.legacy_keep(legacy_rx_tkeep),.legacy_valid(legacy_rx_tvalid),
        .legacy_ready(legacy_rx_tready),.legacy_last(legacy_rx_tlast),.legacy_error(legacy_rx_tuser),
        .hdr_valid(wide_rx_hdr_valid),.hdr_ready(wide_rx_hdr_ready),.src_ip(wide_rx_src_ip),
        .src_port(wide_rx_src_port),.length(wide_rx_length),.m_data(wide_rx_payload_tdata),
        .m_keep(wide_rx_payload_tkeep),.m_valid(wide_rx_payload_tvalid),.m_ready(wide_rx_payload_tready),
        .m_last(wide_rx_payload_tlast),.m_error(wide_rx_payload_tuser),
        .peer_valid(peer_valid),.peer_ip(peer_ip),.peer_port(),.peer_mac(peer_mac),.malformed_cnt(wide_malformed_cnt));
    stream_mac_udp256_tx #(.LOCAL_MAC(LOCAL_MAC),.LOCAL_IP(LOCAL_IP)) wide_tx_i(
        .clk(clk_eth),.rst(rst_eth),.peer_valid(peer_valid),.peer_ip(peer_ip),.peer_mac(peer_mac),
        .static_enable(static_arp_enable),.static_ip(static_peer_ip),.static_mac(static_peer_mac),
        .hdr_valid(wide_tx_hdr_valid),.hdr_ready(wide_tx_hdr_ready),.dst_ip(wide_tx_dst_ip),
        .dst_port(wide_tx_dst_port),.length(wide_tx_length),.s_data(wide_tx_payload_tdata),
        .s_keep(wide_tx_payload_tkeep),.s_valid(wide_tx_payload_tvalid),.s_ready(wide_tx_payload_tready),
        .s_last(wide_tx_payload_tlast),.m_data(fast_tx_tdata),.m_keep(fast_tx_tkeep),
        .m_valid(fast_tx_tvalid),.m_ready(fast_tx_tready),.m_last(fast_tx_tlast),.m_error(fast_tx_tuser));
    stream_packet_mux tx_mux_i(.clk(clk_eth),.rst(rst_eth),
        .a_data(legacy_tx_tdata),.a_keep(legacy_tx_tkeep),.a_valid(legacy_tx_tvalid),
        .a_ready(legacy_tx_tready),.a_last(legacy_tx_tlast),.a_error(legacy_tx_tuser),
        .b_data(fast_tx_tdata),.b_keep(fast_tx_tkeep),.b_valid(fast_tx_tvalid),
        .b_ready(fast_tx_tready),.b_last(fast_tx_tlast),.b_error(fast_tx_tuser),
        .m_data(port_tx_tdata),.m_keep(port_tx_tkeep),.m_valid(port_tx_tvalid),
        .m_ready(port_tx_tready),.m_last(port_tx_tlast),.m_error(port_tx_tuser));

'''
    return text[:start]+declarations+stack+text[end:]


def main():
    paths = TOP + ['v3_qsfp2/' + name for name in V3]
    paths += [str(p.relative_to(SOURCE)).replace('\\', '/')
              for p in (SOURCE / 'vendor').rglob('*.v')]
    for relative in paths:
        source, dest = SOURCE / relative, DEST / relative
        text = source.read_text(encoding='utf-8-sig')
        if source.name in ['awg_eth_core.v', 'awg_udp_port.v', 'arp.v', 'ip_complete_64.v', 'udp_complete_64.v']:
            # Explicit inputs replace the old parameter-only static binding.
            position = text.index('input  wire', text.index('module '))
            text = text[:position] + ('input wire static_arp_enable,\n'
                '    input wire [31:0] static_peer_ip,\n'
                '    input wire [47:0] static_peer_mac,\n    ') + text[position:]
            text = text.replace("32'hc0a82a0a", "32'd0").replace("48'h6cb311217d8e", "48'd0")
            if source.name != 'arp.v':
                # Only the directly nested stack instance receives these ports.
                instance = {'awg_eth_core.v': 'u_udp_port (', 'awg_udp_port.v': 'u_udp_complete (',
                            'ip_complete_64.v': 'arp_inst (', 'udp_complete_64.v': 'ip_complete_64_inst ('}[source.name]
                text = replace_once(text, instance, instance + '\n        .static_arp_enable(static_arp_enable),'
                    '\n        .static_peer_ip(static_peer_ip), .static_peer_mac(static_peer_mac),')
            else:
                text = replace_once(text, "STATIC_ARP_IP != 32'd0 && arp_request_ip == STATIC_ARP_IP",
                    'static_arp_enable && static_peer_ip != 0 && arp_request_ip == static_peer_ip')
                text = text.replace('arp_response_mac_next = STATIC_ARP_MAC;', 'arp_response_mac_next = static_peer_mac;')
        if source.name == 'awg_udp_port.v':
            text = text.replace("UDP_BULK_PORT = 16'd9101", "UDP_BULK_PORT = 16'd9102")
        previous = text
        if source.name == 'awg_eth_core.v':
            text = add_wide_path(text)
        prior_staged = text
        if source.name == 'awg_eth_bridge.sv':
            text = replace_once(text,
                '    wire [31:0] drop_bin_sync = gray_to_bin(drop_gray_sync2);',
                '    reg [31:0] drop_bin_sync;')
            text = replace_once(text,
                '    wire [31:0] rx_drop_delta = drop_bin_sync - drop_bin_seen;\n'
                "    wire [32:0] rx_drop_increment = {1'b0, rx_drop_delta} + bad_header_drop;",
                '    reg [31:0] rx_drop_delta;\n'
                '    reg [32:0] rx_drop_increment;')
            text = replace_once(text,
                '            drop_bin_seen <= 0;\n            rx_dropped_count <= 0;',
                '            drop_bin_seen <= 0;\n            drop_bin_sync <= 0;\n'
                '            rx_drop_delta <= 0;\n            rx_drop_increment <= 0;\n'
                '            rx_dropped_count <= 0;')
            text = replace_once(text,
                '            drop_bin_seen <= drop_bin_sync;',
                '            // Pipeline Gray decoding and event accumulation separately.\n'
                '            drop_bin_sync <= gray_to_bin(drop_gray_sync2);\n'
                '            drop_bin_seen <= drop_bin_sync;\n'
                '            rx_drop_delta <= drop_bin_sync - drop_bin_seen;\n'
                "            rx_drop_increment <= {1'b0, rx_drop_delta} + bad_header_drop;")
        if source.name == 'awg_eth_core.v':
            text = replace_once(text, 'wire protocol_reset;', '''wire protocol_reset;
    wire protocol_tx_reset,protocol_rx_reset;
    wire management_request_reset,management_eth_reset,receive_eth_reset;
     reg [31:0] rx_fifo_overflow_count=0;
    reg mac_reset=1'b1;
    reg ethernet_reset=1'b1;
    stream_reset_sync management_reset_i(.clk(management_clock),.arst(sys_reset),.rst(management_request_reset));
    always @(posedge management_clock) mac_reset<=management_request_reset||!management_locked;
    stream_reset_sync management_eth_reset_i(.clk(clk_eth),.arst(mac_reset),.rst(management_eth_reset));
    stream_reset_sync receive_eth_reset_i(.clk(clk_eth),.arst(protocol_rx_reset),.rst(receive_eth_reset));
     always @(posedge clk_eth) ethernet_reset<=management_eth_reset||protocol_tx_reset;
     assign mac_rx_overflow_cnt=rx_fifo_overflow_count;
     assign rx_link_loss=receive_eth_reset;''')
            text = replace_once(text,'.sys_reset(sys_reset || !management_locked)', '.sys_reset(mac_reset)')
            text = replace_once(text,'.protocol_reset(protocol_reset)',
                '.protocol_reset(protocol_reset), .protocol_tx_reset(protocol_tx_reset), .protocol_rx_reset(protocol_rx_reset)')
            start = text.index('    xpm_cdc_async_rst #(')
            end = text.index('    axis_fifo #(',start)
            text = text[:start]+"    assign rst_eth = ethernet_reset;\n\n"+text[end:]
            text = replace_once(text,
                '.clk(clk_eth), .rst(rst_eth),\n        .s_axis_tdata(mac_rx_tdata)',
                '.clk(clk_eth), .rst(receive_eth_reset),\n        .s_axis_tdata(mac_rx_tdata)')
            text = replace_once(text, '    );\n\n    wire [255:0] legacy_rx_tdata', '''    );
    always @(posedge clk_eth)begin
        if(rst_eth)rx_fifo_overflow_count<=0;
        else if(rx_fifo_overflow)rx_fifo_overflow_count<=rx_fifo_overflow_count+1'b1;
    end

    wire [255:0] legacy_rx_tdata''')
        elif source.name == 'optical_port2_exdes.v':
            text = replace_once(text,'output wire       protocol_reset,',
                'output wire       protocol_reset,\n    output wire protocol_tx_reset,protocol_rx_reset,')
            text = replace_once(text,'assign protocol_reset = user_tx_reset_0 | user_rx_reset_0;',
                'assign protocol_reset = user_tx_reset_0 | user_rx_reset_0;\n  assign protocol_tx_reset=user_tx_reset_0;\n  assign protocol_rx_reset=user_rx_reset_0;')
            text = replace_once(text,'  wire usr_fsm_clk;\n  assign diagnostic_clock = usr_fsm_clk;',
                '  assign diagnostic_clock = dclk;')
            start = text.index('optical_port1_clk_wiz_0 i_CLK_GEN_0')
            end = text.index('optical_port2 DUT',start)
            text = text[:start]+text[end:]
        if dest.exists():
            # Generated Ethernet sources are owned by this staging script.
            # Re-running it must restore exact source/script synchronization.
            if dest.read_text(encoding='utf-8') != text:
                dest.write_text(text, encoding='utf-8', newline='\n')
        else:
            dest.parent.mkdir(parents=True, exist_ok=True)
            dest.write_text(text, encoding='utf-8', newline='\n')
    print(f'NETWORK_STAGED files={len(paths)} default_static_arp=0 data_port=9102')


if __name__ == '__main__':
    main()
