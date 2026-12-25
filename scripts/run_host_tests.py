"""Offline loopback-only test driver. Every child binds/connects 127.0.0.1."""
import argparse
import json
import pathlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
REPORTS = ROOT / 'reports/host_v2'


def benchmark(name, mode, seconds, *, fault=None, limit=0, continuous=False,
              simulator_options=(), host_rate=0):
    port = 19102
    sim_log = REPORTS / f'{name}_simulator.log'
    sim_report = REPORTS / f'{name}_simulator.json'
    command = [sys.executable, '-X', 'utf8', str(ROOT/'host/python/protocol_simulator.py'),
               '--port', str(port), '--seconds', str(seconds+15), '--report', str(sim_report)]
    if fault:
        command.extend(fault)
    command.extend(simulator_options)
    with sim_log.open('w', encoding='utf-8') as output:
        simulator = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT, cwd=ROOT)
        try:
            deadline = time.monotonic()+10
            while time.monotonic() < deadline:
                if '"ready": true' in sim_log.read_text(encoding='utf-8'):
                    break
                if simulator.poll() is not None:
                    raise RuntimeError(sim_log.read_text(encoding='utf-8'))
                time.sleep(0.05)
            else:
                raise RuntimeError('Simulator startup timeout')
            args = [str(ROOT/'build/host/stream_bench.exe'), '--mode', mode, '--seconds', str(seconds),
                    '--port', str(port)]
            if limit:
                args.extend(['--samples', str(limit)])
            if continuous:
                args.append('--continuous')
            if host_rate:
                args.extend(['--rate', str(host_rate)])
            if fault:
                args.append('--allow-faults')
            run = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                 text=True, timeout=seconds+15, cwd=ROOT)
            (REPORTS/f'{name}_bench.log').write_text(run.stdout, encoding='utf-8')
            results = [line[7:] for line in run.stdout.splitlines() if line.startswith('RESULT ')]
            if not results:
                raise RuntimeError(f'No benchmark result in {name}, return code {run.returncode}')
            result = json.loads(results[-1])
            if not fault and (run.returncode or not result['pass']):
                raise AssertionError(result)
            return result
        finally:
            # STOP is part of the software protocol and targets localhost only.
            # Simulator peer is the native library, so terminate after process exit.
            try:
                simulator.wait(timeout=3)
            except subprocess.TimeoutExpired:
                simulator.terminate()
                simulator.wait(timeout=5)
            if sim_report.exists() and 'result' in locals():
                simulated = json.loads(sim_report.read_text(encoding='utf-8'))
                result['simulator'] = simulated
                if not fault:
                    if continuous:
                        assert result['measurement'] == 'continuous_window'
                        assert 0 < result['samples_compared'] <= result['tx_samples']
                        assert simulated['underflow'] == simulated['overflow'] == simulated['seq_err'] == 0
                    else:
                        assert result['tx_samples'] == result['samples_compared'] == simulated['consumed']
                        assert simulated['level'] == 0 and simulated['wraps'] > 0
                elif '--drop-every' in fault:
                    interval = int(fault[fault.index('--drop-every')+1])
                    missing = (result['tx_samples']//2040)//interval
                    assert result['seq_err'] == simulated['seq_err'] == missing
                    assert result['mismatch_words'] == missing*1020
                elif '--reorder-every' in fault:
                    interval = int(fault[fault.index('--reorder-every')+1])
                    reordered = (result['tx_samples']//2040)//interval
                    assert result['seq_err'] == simulated['seq_err'] == reordered*2
                    assert result['mismatch_words'] == reordered*1020


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--long', action='store_true')
    args = parser.parse_args()
    REPORTS.mkdir(exist_ok=True)
    results = []
    def record(result):
        results.append(result)
        (REPORTS/'summary.json').write_text(json.dumps(results, indent=2), encoding='utf-8')
    for mode in ('counter', 'prbs', 'tone'):
        record(benchmark(f'{mode}_continuous', mode, 60 if args.long else 3))
        print(json.dumps(results[-1]), flush=True)
    record(benchmark('finite_counter', 'counter', 10, limit=2040*1000))
    # End beyond a fault boundary so the final injected gap/reorder is resolved.
    record(benchmark('drop_injection', 'counter', 10, fault=['--drop-every', '101'], limit=2040*1123))
    if not results[-1]['seq_err']:
        raise AssertionError('Injected packet loss was not observed')
    record(benchmark('reorder_injection', 'counter', 10, fault=['--reorder-every', '101'], limit=2040*1123))
    if not results[-1]['seq_err']:
        raise AssertionError('Injected reorder was not observed')
    record(benchmark('paced_continuous', 'counter', 2, continuous=True,
                     simulator_options=['--rate', '1000000', '--credit-ms', '20']))
    record(benchmark('paced_underflow', 'counter', 2, continuous=True, host_rate=100000,
                     fault=['--rate', '1000000', '--credit-ms', '20']))
    # Continued low-rate production alternates starvation and recovery. Windows
    # scheduling determines the number of episodes. The final simulator count
    # may include another episode after the active measurement snapshot.
    assert not results[-1]['pass'] and 0 < results[-1]['underflow'] <= results[-1]['simulator']['underflow']
    assert results[-1]['observed_status'] & 1
    (REPORTS/'summary.json').write_text(json.dumps(results, indent=2), encoding='utf-8')
    print('HOST_INTEGRATION_PASS', flush=True)
