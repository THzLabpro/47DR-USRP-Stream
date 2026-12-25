"""UDP 9100 register client. --dry-run emits requests without opening a socket."""
import argparse
import json
import socket
import struct
import time

REQUEST = struct.Struct('<HBBIIHHII')
RESPONSE = struct.Struct('<HBBIIHHHHI')
MAGIC = 0xa7e1
BUILDS = {0xD4B32026: 'v1', 0xD4B42026: 'v2'}
ETH_HZ = 312_500_000


def credit_cycles(rate, watermark, target, requested=None):
    """Reserve three quarters of the smaller window for jitter and return latency."""
    if not 32 <= watermark <= 1 << 31 or watermark % 32:
        raise ValueError('watermark must be 32-byte aligned within 32..2147483648')
    if not 8160 <= target <= 1 << 31 or target // 8160 * 8160 < watermark:
        raise ValueError('target must hold enough whole 8160-byte packets to reach the watermark')
    sample_hz = int(float(rate) * 1_000_000)
    maximum = min(watermark, target) * ETH_HZ // (4 * 4 * sample_hz)
    cycles = min(625000, maximum) if requested is None else requested
    if not 1 <= cycles <= min(maximum, 0xffffffff):
        raise ValueError(f'credit-cycles must be 1..{maximum} for this rate and buffer')
    return cycles


class Control:
    def __init__(self, peer='127.0.0.1', port=9100, timeout=2, dry_run=False):
        self.peer, self.port, self.timeout, self.dry_run = peer, port, timeout, dry_run
        self.sequence = int(time.time_ns() & 0xffffffff) or 1
        self.mailbox_sequence = int(time.time_ns() & 0xffff) or 1

    def transfer(self, address, count, values=None, *, info=False):
        if address % 4 or not 0 < count <= 256:
            raise ValueError('aligned address and 1..256 words required')
        opcode = 3 if info else (1 if values is None else 2)
        self.sequence = (self.sequence+1) & 0xffffffff
        request = REQUEST.pack(MAGIC, 1, opcode, self.sequence, address, 0 if info else count, 0, 0, 0)
        if values is not None:
            if len(values) != count:
                raise ValueError('write length mismatch')
            request += struct.pack('<'+'I'*count, *values)
        if self.dry_run:
            print(json.dumps(dict(peer=self.peer, port=self.port, request_hex=request.hex())))
            return [0]*count if opcode in (1, 3) else []
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.settimeout(self.timeout)
            sock.connect((self.peer, self.port))
            # Same request sequence on retry lets the bridge deduplicate writes.
            for attempt in range(3):
                sock.send(request)
                try:
                    response = sock.recv(4096)
                    break
                except TimeoutError:
                    if attempt == 2:
                        raise
        if len(response) < RESPONSE.size:
            raise RuntimeError('short control response')
        magic, version, op, seq, addr, done, flags, status, error, reserved = RESPONSE.unpack_from(response)
        if (magic, version, op, seq, addr, flags, reserved) != (MAGIC, 1, opcode | 0x80, self.sequence, address, 0, 0):
            raise RuntimeError('control response does not match request')
        if status or done != count:
            raise RuntimeError(f'register access failed status={status} word={error} completed={done}')
        expected = 24 + (count*4 if opcode in (1, 3) else 0)
        if len(response) != expected:
            raise RuntimeError('control response payload length mismatch')
        return list(struct.unpack_from('<'+'I'*count, response, 24)) if opcode in (1, 3) else []

    def read(self, address, count=1):
        return self.transfer(address, count)

    def write(self, address, value):
        self.transfer(address, 1, [value])

    def mailbox(self, opcode, arg0=0, arg1=0):
        """Submit a PS mailbox command and return its two result words."""
        if not 0 <= opcode <= 0xffff or not 0 <= arg0 <= 0xffffffff or not 0 <= arg1 <= 0xffffffff:
            raise ValueError('mailbox opcode and arguments must be unsigned 32-bit values')
        self.mailbox_sequence = (self.mailbox_sequence + 1) & 0xffff
        if self.mailbox_sequence == 0:
            self.mailbox_sequence = 1
        sequence = self.mailbox_sequence
        command = (sequence << 16) | opcode
        if self.dry_run:
            return {'sequence': sequence, 'r0': 0, 'r1': 0, 'error': 0}
        self.write(0x70, arg0)
        self.write(0x74, arg1)
        self.write(0x78, command)
        deadline = time.monotonic() + self.timeout
        while True:
            status = self.read(0x7c)[0]
            busy = bool(status & 1)
            done = (status >> 16) & 0xffff
            error = (status >> 8) & 0xff
            if not busy and done == sequence:
                return {'sequence': sequence, 'r0': self.read(0x80)[0],
                        'r1': self.read(0x84)[0], 'error': error}
            if time.monotonic() >= deadline:
                raise TimeoutError('PS mailbox command did not complete')
            time.sleep(.01)

    def stop(self):
        self.write(0x0c, 0)
        if self.dry_run:
            return
        deadline = time.monotonic()+self.timeout
        while self.read(0x08)[0] & 2:
            if time.monotonic() > deadline:
                raise TimeoutError('stream has not drained accepted DDR transactions')
            time.sleep(.01)

    def firmware(self):
        words = self.transfer(0, 16, info=True)
        if not self.dry_run and words[:2] != [0x41574531, 1]:
            raise RuntimeError('invalid bridge INFO response')
        return {'build_id': f'0x{words[3]:08X}', 'firmware': BUILDS.get(words[3], 'unknown')}

    def status(self):
        stream = dict(zip(('underflow', 'overflow_packets', 'sequence_errors', 'axi_errors',
                          'level_bytes', 'free_bytes', 'consumed_low', 'consumed_high', 'iq_pair_errors'),
                         self.read(0x30, 9)))
        # 0x48 captures the complete consumed counter for the following high word.
        stream['consumed_samples'] = stream.pop('consumed_low') | stream.pop('consumed_high') << 32
        stream.update(self.firmware())
        stream['state'] = self.read(0x08)[0]
        stream['bist_control'] = self.read(0x90)[0]
        words = self.read(0xa0, 12)
        for i, name in enumerate(('bist_written_bytes', 'bist_read_bytes', 'bist_cycles',
                                  'bist_window_written_bytes', 'bist_window_read_bytes')):
            stream[name] = words[i*2] | words[i*2+1] << 32
        stream['bist_compare_errors'], stream['bist_axi_errors'] = words[-2:]
        stream['malformed_packets'] = self.read(0x60)[0]
        stream['mac_rx_overflows'] = self.read(0x64)[0]
        return stream


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--peer', default='127.0.0.1')
    parser.add_argument('--port', type=int, default=9100)
    parser.add_argument('--dry-run', action='store_true')
    commands = parser.add_subparsers(dest='command', required=True)
    read = commands.add_parser('read');read.add_argument('address', type=lambda x:int(x, 0));read.add_argument('--count', type=int, default=1)
    write = commands.add_parser('write');write.add_argument('address', type=lambda x:int(x, 0));write.add_argument('value', type=lambda x:int(x, 0))
    for name in ('status', 'stop', 'clear', 'start'):
        commands.add_parser(name)
    configure = commands.add_parser('configure')
    configure.add_argument('--rate', choices=['500', '250', '125', '62.5'], default='125')
    configure.add_argument('--wide', action='store_true')
    configure.add_argument('--digital-loopback', action='store_true')
    configure.add_argument('--stop-on-gap', action='store_true')
    direction = configure.add_mutually_exclusive_group()
    direction.add_argument('--rx-only', action='store_true')
    direction.add_argument('--tx-only', action='store_true')
    configure.add_argument('--watermark', type=int, default=64 << 20)
    configure.add_argument('--target-buffer-bytes', type=int, default=128 << 20,
                           help='match the host --buffer-bytes for validation')
    configure.add_argument('--credit-cycles', type=int, help='312.5 MHz cycles, auto by default')
    nco = commands.add_parser('nco')
    nco.add_argument('action', choices=['get', 'set'])
    nco.add_argument('target', type=lambda x: int(x, 0))
    nco.add_argument('freq_khz', nargs='?', type=int)
    dsa = commands.add_parser('dsa')
    dsa.add_argument('action', choices=['get', 'set'])
    dsa.add_argument('channel', type=lambda x: int(x, 0))
    dsa.add_argument('attenuation', nargs='?', type=int)
    vop = commands.add_parser('vop')
    vop.add_argument('action', choices=['get', 'set'])
    vop.add_argument('channel', type=lambda x: int(x, 0))
    vop.add_argument('ua', nargs='?', type=int)
    bist = commands.add_parser('bist');bist.add_argument('mode', choices=['off', 'write', 'read', 'duplex', 'clear'])
    args = parser.parse_args()
    control = Control(args.peer, args.port, dry_run=args.dry_run)
    if args.command == 'read':
        print(json.dumps(control.read(args.address, args.count)))
    elif args.command == 'write':
        control.write(args.address, args.value)
    elif args.command == 'status':
        print(json.dumps(control.status(), indent=2))
    elif args.command == 'stop':
        control.stop()
    elif args.command == 'clear':
        control.stop();control.write(0x0c, 8)
    elif args.command == 'start':
        old = control.read(0x0c)[0]
        control.write(0x0c, old | 1)
    elif args.command == 'configure':
        if args.digital_loopback and (args.rx_only or args.tx_only):
            parser.error('digital loopback requires both directions')
        try:
            cycles = credit_cycles(args.rate, args.watermark, args.target_buffer_bytes, args.credit_cycles)
        except ValueError as exc:
            parser.error(str(exc))
        control.stop()
        flags = int(args.digital_loopback)*2+int(args.stop_on_gap)*4
        flags |= int(args.rx_only) << 4
        flags |= int(args.tx_only) << 5
        control.write(0x0c, flags | 8)
        control.write(0x10, ['500', '250', '125', '62.5'].index(args.rate))
        control.write(0x14, args.watermark)
        control.write(0x28, int(args.wide))
        control.write(0x2c, cycles)
        # Leave stream stopped. The separate start command arms HELLO/data.
        control.write(0x0c, flags)
    elif args.command == 'nco':
        if args.action == 'get':
            result = control.mailbox(0x0020, args.target)
        else:
            if args.freq_khz is None:
                parser.error('nco set requires freq_khz')
            result = control.mailbox(0x0021, args.target, args.freq_khz & 0xffffffff)
        print(json.dumps(result))
    elif args.command == 'dsa':
        if args.action == 'get':
            result = control.mailbox(0x0022, args.channel)
        else:
            if args.attenuation is None:
                parser.error('dsa set requires attenuation in 0.1 dB units')
            result = control.mailbox(0x0023, args.channel, args.attenuation)
        print(json.dumps(result))
    elif args.command == 'vop':
        if args.action == 'get':
            result = control.mailbox(0x0010, args.channel)
        else:
            if args.ua is None:
                parser.error('vop set requires current in microamps')
            result = control.mailbox(0x0011, args.channel, args.ua)
        print(json.dumps(result))
    elif args.command == 'bist':
        if args.mode not in ('off', 'clear'):
            control.stop()
        control.write(0x90, dict(off=0, write=3, read=5, duplex=7, clear=8)[args.mode])


if __name__ == '__main__':
    main()
