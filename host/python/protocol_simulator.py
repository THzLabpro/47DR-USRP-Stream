"""Deterministic sample-timeline model and localhost-only UDP protocol simulator.

No board connection or hardware rate claim. Counters are events, overflow is
whole packets, late packets never rewind the sample timeline.
"""
import argparse
from collections import deque
import json
import math
import socket
import struct
import time

MAGIC, VERSION = 0x4753, 1
TX, RX, CREDIT, HELLO, STOP = 1, 2, 3, 4, 5
HEADER = struct.Struct('<HBBHHQQQ')
STAT = struct.Struct('<HBBHHQQQIIII')


class RingModel:
    def __init__(self, capacity=1 << 20, watermark=16320, stop_on_gap=False):
        if capacity < 8160 or capacity % 4 or not 0 <= watermark <= capacity:
            raise ValueError('invalid capacity/watermark')
        self.capacity, self.watermark = capacity, watermark
        self.memory = bytearray(capacity)
        self.write_count = self.read_count = self.level = 0
        self.expected_pkt = self.expected_sample = 0
        self.underflow = self.overflow = self.seq_err = 0
        self.consumed = self.output_sample = self.rx_pkt = 0
        self.running = self.stopped = self.starved = False
        self.stop_on_gap = stop_on_gap
        self.received_packets = 0
        self.wraps = 0

    def _write(self, payload):
        n = len(payload)
        old_wraps = self.write_count // self.capacity
        offset = self.write_count % self.capacity
        first = min(n, self.capacity - offset)
        self.memory[offset:offset+first] = payload[:first]
        self.memory[:n-first] = payload[first:]
        self.write_count += n
        self.wraps += self.write_count // self.capacity - old_wraps
        self.level += n

    def accept(self, pkt_seq, sample_seq, payload):
        n = len(payload) // 4
        if self.stopped or not n or len(payload) % 4 or n > 2040:
            return False
        if pkt_seq < self.expected_pkt or sample_seq < self.expected_sample:
            self.seq_err += 1
            return False
        gap = sample_seq - self.expected_sample
        sequence_fault = pkt_seq != self.expected_pkt or gap != 0
        if sequence_fault:
            self.seq_err += max(1, pkt_seq - self.expected_pkt)
            if self.stop_on_gap:
                self.stopped = True
                self.running = False
                return False
        needed = gap * 4 + len(payload)
        if needed > self.capacity - self.level:
            self.overflow += 1
            # Reject atomically. A later packet makes the missing timeline explicit.
            return False
        if gap:
            self._write(bytes(gap * 4))
        self._write(payload)
        self.expected_pkt, self.expected_sample = pkt_seq + 1, sample_seq + n
        self.received_packets += 1
        if not self.running and self.level >= self.watermark:
            self.running = True
        return True

    def consume(self, n, allow_zero=True):
        if not self.running or self.stopped:
            return None
        size = n * 4
        if self.level < size:
            if not allow_zero:
                return None
            if not self.starved:
                self.underflow += 1
            self.starved = True
            # Consume remaining complete samples first, then explicit zeros.
            take = self.level
        else:
            take = size
            self.starved = False
        offset = self.read_count % self.capacity
        first = min(take, self.capacity-offset)
        data = bytes(self.memory[offset:offset+first] + self.memory[:take-first])
        self.read_count += take
        self.level -= take
        self.consumed += take // 4
        seq = self.output_sample
        self.output_sample += n
        return seq, data + bytes(size-take)

    def credit(self, snapshot):
        return STAT.pack(MAGIC, VERSION, CREDIT, 0, 0, self.consumed,
                         self.capacity-self.level, self.level,
                         self.underflow, self.overflow, self.seq_err, snapshot)

    def summary(self):
        return {k: getattr(self, k) for k in ('capacity', 'level', 'wraps', 'received_packets',
                'consumed', 'output_sample', 'underflow', 'overflow', 'seq_err')}


def run(args):
    model = RingModel(args.capacity, args.watermark, args.stop_on_gap)
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 16 << 20)
    sock.bind(('127.0.0.1', args.port))
    sock.settimeout(0.0005)
    peer = None
    begin = time.monotonic()
    next_credit, next_output, snapshot = begin, begin, 0
    rx_queue = deque()
    input_count = sent_packets = rx_drops = malformed = 0
    held = None
    print(json.dumps({'ready': True, 'address': sock.getsockname(), 'evidence': 'software_simulator'}), flush=True)
    try:
        while time.monotonic()-begin < args.seconds:
            now = time.monotonic()
            try:
                data, address = sock.recvfrom(9000)
            except socket.timeout:
                data = None
            if data:
                if peer is not None and address != peer:
                    continue
                if len(data) < 32:
                    malformed += 1
                    continue
                magic, ver, typ, stream, n, pkt, seq, fmt = HEADER.unpack_from(data)
                if (magic, ver, stream) != (MAGIC, VERSION, 0):
                    malformed += 1
                    continue
                if typ == HELLO:
                    peer = address
                    next_credit = now
                elif typ == STOP:
                    break
                elif typ == TX and len(data) == 32+n*4 and 0 < n <= 2040 and n % 8 == 0 and fmt & 255 == 1:
                    input_count += 1
                    if args.drop_every and input_count % args.drop_every == 0:
                        continue
                    if args.reorder_every and input_count % args.reorder_every == 0:
                        held = (pkt, seq, data[32:])
                        continue
                    model.accept(pkt, seq, data[32:])
                    if held:
                        model.accept(*held)
                        held = None
                else:
                    malformed += 1
            if peer and now >= next_output:
                # demand mode is deterministic software transport, paced mode models
                # an unpausable ADC/DAC tick and therefore exposes starvation.
                out = model.consume(2040, allow_zero=args.rate > 0)
                if out:
                    seq, payload = out
                    st = bool(model.underflow) | (bool(model.overflow) << 1) | (bool(model.seq_err) << 2)
                    frame = HEADER.pack(MAGIC, VERSION, RX, 0, 2040, model.rx_pkt, seq, 1 | st << 8) + payload
                    model.rx_pkt += 1
                    if len(rx_queue) >= args.rx_packets:
                        model.overflow += 1
                        rx_drops += 1
                    else:
                        rx_queue.append(frame)
                next_output = now + (2040/args.rate if args.rate else 0)
            if peer and rx_queue and not (args.rx_pause_start <= now-begin < args.rx_pause_start+args.rx_pause_seconds):
                frame = rx_queue.popleft()
                if not args.rx_drop_every or (sent_packets+1) % args.rx_drop_every:
                    sock.sendto(frame, peer)
                sent_packets += 1
            if peer and now >= next_credit:
                snapshot = (snapshot+1) & 0xffffffff
                sock.sendto(model.credit(snapshot), peer)
                next_credit = now+args.credit_ms/1000
    finally:
        result = {**model.summary(), 'rx_packets': sent_packets, 'rx_drops': rx_drops,
                  'malformed': malformed, 'evidence': 'software_simulator'}
        print(json.dumps(result), flush=True)
        if args.report:
            with open(args.report, 'w', encoding='utf-8') as file:
                json.dump(result, file, indent=2)
        sock.close()


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--port', type=int, default=19102)
    parser.add_argument('--seconds', type=float, default=90)
    parser.add_argument('--capacity', type=int, default=1 << 20)
    parser.add_argument('--watermark', type=int, default=16320)
    parser.add_argument('--rate', type=float, default=0, help='zero selects demand-driven transport verification')
    parser.add_argument('--credit-ms', type=float, default=2)
    parser.add_argument('--drop-every', type=int, default=0)
    parser.add_argument('--reorder-every', type=int, default=0)
    parser.add_argument('--stop-on-gap', action='store_true')
    parser.add_argument('--rx-packets', type=int, default=128)
    parser.add_argument('--rx-drop-every', type=int, default=0)
    parser.add_argument('--rx-pause-start', type=float, default=math.inf)
    parser.add_argument('--rx-pause-seconds', type=float, default=0)
    parser.add_argument('--report')
    run(parser.parse_args())
