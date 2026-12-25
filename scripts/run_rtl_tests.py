"""Run the offline xsim suite and retain logs separately from the work files."""
import argparse
import os
from pathlib import Path
import shutil
import string
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def resolve_vivado_bin(explicit=None):
    candidates = []
    if explicit:
        candidates.append(Path(explicit))
    if os.environ.get('VIVADO_BIN'):
        candidates.append(Path(os.environ['VIVADO_BIN']))
    if os.environ.get('AMD_TOOLS_ROOT'):
        candidates.append(Path(os.environ['AMD_TOOLS_ROOT']) / 'Vivado/bin')
    if os.environ.get('XILINX_VIVADO'):
        candidates.append(Path(os.environ['XILINX_VIVADO']) / 'bin')
    which_xvlog = shutil.which('xvlog')
    if which_xvlog:
        candidates.append(Path(which_xvlog).resolve().parent)
    for letter in string.ascii_uppercase:
        drive = Path(f'{letter}:/')
        if drive.exists():
            candidates.append(drive / 'AMDDesignTools/2025.2/Vivado/bin')
            candidates.append(drive / 'Xilinx/2025.2/Vivado/bin')
            candidates.append(drive / 'Xilinx/Vivado/2025.2/bin')
    for candidate in candidates:
        if (candidate / 'xvlog.bat').is_file() or (candidate / 'xvlog').is_file():
            return candidate.resolve()
    raise FileNotFoundError(
        'Vivado xsim tools not found. Set AMD_TOOLS_ROOT / VIVADO_BIN or pass --vivado-bin.'
    )


TESTS = """axi_ring axi_ring_capacity ingress rx halfband halfband_reference aux
rate_chain loopback control endpoint cdc fabric mac256 bist iq_pair packet_mux
control_drop ddr_shared mac256_line system_flow""".split()
TESTS = ['tb_stream_' + test for test in TESTS]


def integration_source():
    # Take the actual generated top connections, including direction and STOP
    # gates. Only replace the IP boundaries and reduce the DDR address space.
    top = (ROOT/'rtl/stream_top.sv').read_text()
    def section(start, end):
        i = top.index(start)
        return top[i:top.index(end, i)]
    return '\n'.join((
        section('    wire enable,clear_stream', '    assign s30_axis_tdata'),
        section('    stream_control  control_i', '    reg bist_selected'),
        section('    wire [255:0] ep_to_fab_data', '    wire  rx_hdr_valid').replace(
            'stream_fabric  fabric_i', 'stream_fabric #(.ADDR_WIDTH(18)) fabric_i'),
        section('    wire [255:0] endpoint_rx_data', '    wire [255:0] narrow_rx_data'),
        section('    stream_udp_endpoint  endpoint_i', 'endmodule')))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('tests', nargs='*')
    parser.add_argument('--log-root', type=Path, default=ROOT/'reports/rtl_v2')
    parser.add_argument('--vivado-bin', type=Path, default=None)
    args = parser.parse_args()
    vivado_bin = resolve_vivado_bin(args.vivado_bin)
    tests = args.tests or TESTS
    if not set(tests) <= set(TESTS):
        parser.error('unknown test')
    logs = args.log_root.resolve()
    logs.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, PROCESSOR_ARCHITECTURE='AMD64')
    env.pop('NoDefaultCurrentDirectoryInExePath', None)
    axis = ROOT/'rtl/eth/vendor/verilog-ethernet/lib/axis/rtl'
    sources = [f for f in sorted((ROOT/'rtl').glob('*.sv'))
               if f.name not in ('ddr_bandwidth_top.sv', 'stream_top.sv')]
    sources += sorted((ROOT/'sim').glob('tb_*.sv'))
    sources += [ROOT/'rtl/eth/awg_eth_bridge.sv', axis/'axis_async_fifo.v',
                axis/'axis_fifo.v', vivado_bin.parent/'data/verilog/src/glbl.v']
    with tempfile.TemporaryDirectory(prefix='stream_xsim_') as work:
        (Path(work)/'stream_integration.svh').write_text(integration_source())
        def run(tool, log, *options):
            with (logs/log).open('w') as output:
                subprocess.run([vivado_bin/(tool+'.bat'), *options], cwd=work, env=env,
                               stdout=output, stderr=subprocess.STDOUT, check=True,
                               creationflags=subprocess.BELOW_NORMAL_PRIORITY_CLASS)
        run('xvlog', 'xvlog.log', '--sv', '-i', work, *sources)
        with (logs/'rtl_test_summary.log').open('w') as summary:
            for test in tests:
                run('xelab', test+'_elaborate.log', test, 'glbl', '-L', 'xpm',
                    '-L', 'unisims_ver', '-mt', '4', '-s', test, '--debug', 'typical')
                log = logs/(test+'_xsim.log')
                run('xsim', test+'_console.log', test, '-runall', '-log', log)
                result = log.read_text(errors='replace')
                if 'TEST_PASS' not in result or any(s in result for s in ('Fatal:', 'Error:', 'FAIL')):
                    raise RuntimeError(f'{test} failed, see {log}')
                print(test, 'PASS', flush=True)
                for line in result.splitlines():
                    if 'TEST_PASS' in line:
                        print(test, line, file=summary, flush=True)


if __name__ == '__main__':
    main()
