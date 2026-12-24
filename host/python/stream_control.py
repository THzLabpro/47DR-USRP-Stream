"""UDP 9100 register client. --dry-run emits requests without opening a socket."""
import argparse
import json
import socket
import struct
import time

REQUEST = struct.Struct('<HBBIIHHII')
RESPONSE = struct.Struct('<HBBIIHHHHI')
MAGIC = 0xa7e1


class Control:
    def __init__(self, peer='127.0.0.1', port=9100, timeout=2, dry_run=False):
        self.peer, self.port, self.timeout, self.dry_run = peer, port, timeout, dry_run
        self.sequence = int(time.time_ns() & 0xffffffff) or 1

    def transfer(self, address, count, values=None):
        if address % 4 or not 0 < count <= 256:
            raise ValueError('aligned address and 1..256 words required')
        opcode = 1 if values is None else 2
        self.sequence = (self.sequence+1) & 0xffffffff
        request = REQUEST.pack(MAGIC, 1, opcode, self.sequence, address, count, 0, 0, 0)
        if values is not None:
            if len(values) != count:
                raise ValueError('write length mismatch')
            request += struct.pack('<'+'I'*count, *values)
        if self.dry_run:
            print(json.dumps(dict(peer=self.peer, port=self.port, request_hex=request.hex())))
            return [0]*count if opcode == 1 else []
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
        expected = 24 + (count*4 if opcode == 1 else 0)
        if len(response) != expected:
            raise RuntimeError('control response payload length mismatch')
        return list(struct.unpack_from('<'+'I'*count, response, 24)) if opcode == 1 else []

    def read(self, address, count=1):
        return self.transfer(address, count)

    def write(self, address, value):
        self.transfer(address, 1, [value])

    def stop(self):
        self.write(0x0c, 0)
        if self.dry_run:
            return
        deadline = time.monotonic()+self.timeout
        while self.read(0x08)[0] & 2:
            if time.monotonic() > deadline:
                raise TimeoutError('stream has not drained accepted DDR transactions')
            time.sleep(.01)

    def status(self):
        stream = dict(zip(('underflow', 'overflow_packets', 'sequence_errors', 'axi_errors',
                          'level_bytes', 'free_bytes', 'consumed_low', 'consumed_high', 'iq_pair_errors'),
                         self.read(0x30, 9)))
        # 0x48 captures the complete consumed counter for the following high word.
        stream['consumed_samples'] = stream.pop('consumed_low') | stream.pop('consumed_high') << 32
        stream['state'] = self.read(0x08)[0]
        stream['bist_control'] = self.read(0x90)[0]
        words = self.read(0xa0, 12)
        for i, name in enumerate(('bist_written_bytes', 'bist_read_bytes', 'bist_cycles',
                                  'bist_window_written_bytes', 'bist_window_read_bytes')):
            stream[name] = words[i*2] | words[i*2+1] << 32
        stream['bist_compare_errors'], stream['bist_axi_errors'] = words[-2:]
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
    configure.add_argument('--watermark', type=int, default=64 << 20)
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
        if args.watermark < 32 or args.watermark > 1 << 31 or args.watermark % 32:
            parser.error('watermark must be 32-byte aligned within 32..2147483648')
        control.stop()
        flags = int(args.digital_loopback)*2+int(args.stop_on_gap)*4
        control.write(0x0c, flags | 8)
        control.write(0x10, ['500', '250', '125', '62.5'].index(args.rate))
        control.write(0x14, args.watermark)
        control.write(0x28, int(args.wide))
        # Leave stream stopped. The separate start command arms HELLO/data.
        control.write(0x0c, flags)
    elif args.command == 'bist':
        if args.mode not in ('off', 'clear'):
            control.stop()
        control.write(0x90, dict(off=0, write=3, read=5, duplex=7, clear=8)[args.mode])


if __name__ == '__main__':
    main()
