"""Package only the fully signed-off system and its newly compiled firmware."""
from pathlib import Path
import hashlib
import shutil
import zipfile

ROOT = Path(__file__).resolve().parents[1]
DEST = ROOT.parents[1] / '01_board_release' / 'v3_0_stream'


def sha256(path):
    with path.open('rb') as source:
        return hashlib.file_digest(source, 'sha256').hexdigest()


def main():
    metrics_path = ROOT / 'reports/system/metrics.txt'
    metrics = dict(line.split('=', 1) for line in metrics_path.read_text().splitlines() if '=' in line)
    assert metrics['PASS'] == '1', 'Complete system has not passed signoff'
    assert metrics['SCOPE'] == 'FULL_STAGE_A_AND_WIDE_SYSTEM'
    assert all(float(metrics[name]) >= 0 for name in ('WNS_ns', 'WHS_ns', 'WPWS_ns'))
    assert metrics['DRC_errors'] == metrics['Critical_CDC'] == '0'
    assert metrics['No_clock'] == metrics['Unconstrained_internal'] == '0'
    assert float(metrics['Bus_skew_min_ns']) >= 0 and int(metrics['Bus_skew_paths']) > 0
    files = {
        'rf_usrp_stream_v1.bit': ROOT/'build/system/rf_usrp_stream_v1.bit',
        'rf_usrp_stream_v1.xsa': ROOT/'build/system/rf_usrp_stream_v1.xsa',
        'rf_usrp_stream_init.elf': ROOT/'build/firmware/rf_usrp_stream_init.elf',
        'program_stream.tcl': ROOT/'scripts/program_stream.tcl',
        'restore_current.tcl': ROOT/'scripts/restore_current.tcl',
    }
    for source in files.values():
        assert source.is_file() and source.stat().st_size, source
    firmware_artifacts = dict(line.split('=', 1) for line in
                              (ROOT/'build/firmware/artifacts.txt').read_text(encoding='utf-8-sig').splitlines()
                              if '=' in line)
    assert firmware_artifacts['xsa_sha256'].lower() == sha256(files['rf_usrp_stream_v1.xsa']), \
        'Firmware BSP was not built from the final system XSA'
    assert firmware_artifacts['elf_sha256'].lower() == sha256(files['rf_usrp_stream_init.elf']), \
        'Firmware ELF differs from its build manifest'
    symbols = {}
    for line in (ROOT/'build/firmware/symbols.txt').read_text().splitlines():
        fields = line.split()
        if len(fields) == 3:
            symbols[fields[2]] = int(fields[0], 16)
    names = ['awg_clock_ready', 'awg_pl_program_ack', 'awg_init_log', 'awg_init_log_length', 'init_stage_debug']
    assert all(name in symbols for name in names), 'Initialization symbols are missing'
    DEST.mkdir(parents=True, exist_ok=True)
    for name, source in files.items():
        shutil.copy2(source, DEST/name)
    with zipfile.ZipFile(files['rf_usrp_stream_v1.xsa']) as archive:
        bitstreams = [name for name in archive.namelist() if name.endswith('.bit')]
        assert len(bitstreams) == 1, bitstreams
        assert hashlib.sha256(archive.read(bitstreams[0])).hexdigest() == sha256(files['rf_usrp_stream_v1.bit']), \
            'Embedded XSA bitstream differs from the published bitstream'
        candidates = [name for name in archive.namelist() if Path(name).name == 'psu_init.tcl']
        assert len(candidates) == 1, candidates
        (DEST/'psu_init.tcl').write_bytes(archive.read(candidates[0]))
    (DEST/'init_protocol.txt').write_text('protocol_version 1\n'+''.join(
        f'{name} 0x{symbols[name]:016x}\n' for name in names), encoding='ascii')
    reports = DEST/'reports'
    reports.mkdir(exist_ok=True)
    for source in (ROOT/'reports/system').glob('*'):
        if (source.suffix in ('.rpt', '.txt') and source.name not in
                {'temporary_directory.txt', 'cdc_synth_waived.rpt', 'waivers_synth.rpt'}
                and not source.name.startswith('attempt')):
            shutil.copy2(source, reports/source.name)
    for source in [ROOT/'build/firmware/size.txt', ROOT/'build/firmware/artifacts.txt',
                   ROOT/'reports/baseline_verification.json', ROOT/'reports/rtl_test_summary.log']:
        shutil.copy2(source, reports/source.name)
    (DEST/'SHA256SUMS.txt').write_text(''.join(
        f'{sha256(path)}  {path.relative_to(DEST).as_posix()}\n'
        for path in sorted(DEST.rglob('*')) if path.is_file() and path.name != 'SHA256SUMS.txt'), encoding='utf-8')
    print(f'STREAM_RELEASE_PACKAGED path={DEST}')


if __name__ == '__main__':
    main()
