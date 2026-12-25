"""Loopback tests for the native stream DLL and continuous benchmark gates."""
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
BENCH = ROOT / 'build/host/stream_bench.exe'
PEER = ROOT / 'build/host/test_native.exe'


def available_udp_port():
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(('127.0.0.1', 0))
        return sock.getsockname()[1]


def run_case(mode, *bench_args, seconds=2.0):
    port = available_udp_port()
    peer = subprocess.Popen([str(PEER), '--peer', str(port), mode, '12'],
                            cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        # The library repeats HELLO until the local peer has bound its socket.
        time.sleep(0.05)
        if peer.poll() is not None:
            raise RuntimeError(f'local UDP peer exited early with {peer.returncode}')
        command = [str(BENCH), '--mode', 'tone', '--tone', '0.0123', '--ip', '127.0.0.1',
                   '--port', str(port), '--seconds', str(seconds), *map(str, bench_args)]
        run = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             text=True, encoding='utf-8', errors='replace', timeout=seconds + 8)
        matches = re.findall(r'^RESULT (\{.*\})$', run.stdout, re.MULTILINE)
        if not matches:
            raise AssertionError(f'benchmark omitted RESULT, exit={run.returncode}, output={run.stdout[-2000:]}')
        return run.returncode, json.loads(matches[-1])
    finally:
        if peer.poll() is None:
            peer.terminate()
        try:
            peer.wait(timeout=3)
        except subprocess.TimeoutExpired:
            peer.kill()
            peer.wait(timeout=3)


@unittest.skipUnless(os.name == 'nt', 'native host stream tests require Windows')
class HostStreamTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if not BENCH.is_file() or not PEER.is_file():
            raise unittest.SkipTest('run scripts/build_host.ps1 before native stream tests')

    def test_native_pacing(self):
        result = subprocess.run([str(PEER), '--pacing'], capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn('TX_PACING_TEST_PASS', result.stdout)
        print(result.stdout.rstrip())

    def test_full_credit_window_echo(self):
        code, result = run_case('batched', '--continuous', '--tone', '0.03125', '--buffer-bytes',
                                64 << 20, '--wide', seconds=2.0)
        self.assertEqual(code, 0, result)
        self.assertTrue(result['pass'], result)
        self.assertGreater(result['samples_compared'] * 4, 64 << 20)
        self.assertEqual(result['rx_sequence_gaps'], 0)
        print('FULL_WINDOW_ECHO ' + json.dumps(result))

    def test_steady_tone_direction_and_packet_boundary(self):
        import sys
        sys.path.insert(0, str(ROOT/'host/python'))
        from protocol_simulator import HEADER, STAT, MAGIC, VERSION, HELLO, RX, TX, CREDIT
        import math
        import struct
        for sign, jump in ((1, False), (-1, False), (1, True)):
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as peer:
                peer.bind(('127.0.0.1', 0))
                peer.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 << 20)
                peer.settimeout(3)
                command = [str(BENCH), '--port', str(peer.getsockname()[1]), '--mode', 'tone',
                           '--tone', '0.375', '--samples', str(100*2040), '--amplitude', '2048',
                           '--seconds', '4', '--tx-gbps', '0.1']
                with subprocess.Popen(command, stdout=subprocess.PIPE, text=True) as proc:
                    for k in range(101):
                        data, addr = peer.recvfrom(9000)
                        _, _, kind, _, n, pkt, seq, _ = HEADER.unpack_from(data)
                        self.assertEqual(kind, TX if k else HELLO)
                        if k:
                            # A startup inversion must not contaminate the steady window.
                            polarity = -1 if k == 1 or (jump and k >= 80) else 1
                            values = struct.unpack_from('<4080h', data, 32)
                            payload = struct.pack('<4080h', *(v*polarity*(sign if j%2 else 1)
                                                              for j,v in enumerate(values)))
                            peer.sendto(HEADER.pack(MAGIC, VERSION, RX, 0, n, pkt, seq, 1)+payload, addr)
                        peer.sendto(STAT.pack(MAGIC, VERSION, CREDIT, 0, 0, k*2040,
                                              1 << 20, 0, 0, 0, 0, k+1), addr)
                    output, _ = proc.communicate(timeout=6)
                    self.assertEqual(proc.returncode, 0, output)
                    result = json.loads(output.split('RESULT ')[-1])
                    self.assertEqual(result['steady_samples'], 204000-131072)
                    self.assertEqual(result['steady_pairs'], result['steady_samples']-1)
                    self.assertEqual(result['steady_reference'], sign*0.375)
                    self.assertAlmostEqual(result['rx_rms_dbfs'], -12.04, places=2)
                    self.assertAlmostEqual(result['steady_phase_step_max_rad'], math.pi if jump else 0, places=6)
                    if sign == 1:
                        self.assertAlmostEqual(result['max_phase_step_error_rad'], math.pi, places=6)

    def test_periodic_tone_limited_echo(self):
        code, result = run_case('batched', '--continuous', '--tone', '0.03125', '--buffer-bytes',
                                1048576, '--tx-gbps', '1.28', seconds=1.5)
        self.assertEqual(code, 0, result)
        self.assertTrue(result['pass'], result)
        expected = 1.28e9 * 2040 / (8 * 8258)
        self.assertLess(abs(result['achieved_sps'] / expected - 1), 0.10, result)
        print('LIMITED_ECHO ' + json.dumps(result))

    def test_high_throughput_has_no_timer_collapse(self):
        code, result = run_case('fast', '--continuous', '--rate', '40e6', seconds=1.5)
        self.assertEqual(code, 0, result)
        self.assertTrue(result['pass'], result)
        self.assertGreaterEqual(result['achieved_sps'], 36e6, result)
        self.assertLess(result['max_stall_ms'], 15.6, result)
        print('HOST_STREAM_HIGH_THROUGHPUT ' + json.dumps({
            'achieved_msps': round(result['achieved_sps'] / 1e6, 3),
            'max_stall_ms': result['max_stall_ms']}, separators=(',', ':')))

    def test_immediate_credit_after_tx_is_accepted(self):
        code, result = run_case('fast', '--samples', 2040 * 64, seconds=2.0)
        self.assertEqual(code, 0, result)
        self.assertTrue(result['pass'], result)
        self.assertEqual(result['tx_samples'], result['consumed_samples'])
        self.assertEqual(result['samples_compared'], 2040 * 64)
        print('HOST_STREAM_IMMEDIATE_CREDIT ' + json.dumps({
            'tx_samples': result['tx_samples'], 'consumed_samples': result['consumed_samples'],
            'samples_compared': result['samples_compared']}, separators=(',', ':')))

    def test_midstream_stall_fails_continuous_benchmark(self):
        code, result = run_case('stall4', '--continuous', seconds=1.8)
        self.assertNotEqual(code, 0, result)
        self.assertFalse(result['pass'], result)
        self.assertGreaterEqual(result['max_stall_ms'], 500, result)
        self.assertTrue(result['status'] & (8 | 16), result)
        print('HOST_STREAM_STALL_REJECTED ' + json.dumps({
            'samples_compared': result['samples_compared'], 'max_stall_ms': result['max_stall_ms'],
            'status': result['status']}, separators=(',', ':')))

    def test_rate_below_request_fails_continuous_benchmark(self):
        code, result = run_case('rate2m', '--continuous', '--rate', '20e6', seconds=1.5)
        self.assertNotEqual(code, 0, result)
        self.assertFalse(result['pass'], result)
        self.assertLess(result['achieved_sps'], 18e6, result)
        self.assertGreaterEqual(result['samples_compared'], 2040, result)
        print('HOST_STREAM_RATE_REJECTED ' + json.dumps({
            'requested_msps': 20.0, 'achieved_msps': round(result['achieved_sps'] / 1e6, 3),
            'max_stall_ms': result['max_stall_ms']}, separators=(',', ':')))


if __name__ == '__main__':
    unittest.main(verbosity=2)
