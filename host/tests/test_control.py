import pathlib
import socket
import struct
import sys
import threading
import unittest
from unittest import mock
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]/'python'))
import stream_control
from stream_control import Control, REQUEST, RESPONSE, MAGIC


class ControlTests(unittest.TestCase):
    def test_wire_sizes(self):
        self.assertEqual(REQUEST.size, 24)
        self.assertEqual(RESPONSE.size, 24)

    def test_build_info(self):
        for build, version in [(0xD4B32026, 'v1'), (0xD4B42026, 'v2'), (7, 'unknown')]:
            ctl = Control()
            with mock.patch.object(socket, 'socket') as make_socket:
                sock = make_socket.return_value.__enter__.return_value
                sock.recv.return_value = RESPONSE.pack(MAGIC, 1, 0x83, (ctl.sequence+1)&0xffffffff,
                                                       0, 16, 0, 0, 0, 0) + struct.pack(
                    '<16I', 0x41574531, 1, 256, build, *([0]*12))
                self.assertEqual(ctl.firmware(), {'firmware': version, 'build_id': f'0x{build:08X}'})
                request = REQUEST.unpack(sock.send.call_args.args[0])
                self.assertEqual((request[2], request[4], request[5]), (3, 0, 0))

    def test_credit_interval_and_packet_rounding(self):
        cycles = stream_control.credit_cycles
        self.assertEqual(cycles('500', 64 << 20, 128 << 20), 625000)
        self.assertEqual(cycles('500', 65536, 131072), 2560)
        self.assertEqual(cycles('125', 65536, 131072, 10000), 10000)
        for target, interval in [(65536, 100), (131072, 0), (131072, 2561)]:
            with self.assertRaises(ValueError):
                cycles('500', 65536, target, interval)
        with mock.patch.object(stream_control, 'Control') as ctl, mock.patch.object(
                sys, 'argv', ['stream_control.py', 'configure', '--credit-cycles', '1250',
                              '--watermark', '65536', '--target-buffer-bytes', '131072']):
            stream_control.main()
            ctl.return_value.write.assert_any_call(0x2c, 1250)

    def test_validation(self):
        control = Control(dry_run=True)
        with self.assertRaises(ValueError):
            control.read(1)
        with self.assertRaises(ValueError):
            control.read(0, 0)

    def test_localhost_register_round_trip(self):
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.bind(('127.0.0.1', 0));sock.settimeout(5)
        errors = []
        values = [0x47535431, 0x12345678]
        def serve():
            try:
                for _ in range(2):
                    data, peer = sock.recvfrom(2048)
                    magic, version, op, seq, address, count, flags, status, reserved = REQUEST.unpack_from(data)
                    self.assertEqual((magic, version, flags, status, reserved), (MAGIC, 1, 0, 0, 0))
                    if op == 2:
                        values[:] = struct.unpack_from('<II', data, 24)
                    response = RESPONSE.pack(MAGIC, 1, op | 128, seq, address, count, 0, 0, 0, 0)
                    if op == 1:
                        response += struct.pack('<II', *values)
                    sock.sendto(response, peer)
            except BaseException as exc:
                errors.append(exc)
        thread = threading.Thread(target=serve);thread.start()
        try:
            control = Control(port=sock.getsockname()[1])
            control.transfer(0x20, 2, [0x89abcdef, 0x10203040])
            self.assertEqual(control.read(0x20, 2), [0x89abcdef, 0x10203040])
            thread.join(5)
            self.assertFalse(thread.is_alive())
            self.assertEqual(errors, [])
        finally:
            sock.close()

    def test_mailbox_poll_and_argument_encoding(self):
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.bind(('127.0.0.1', 0));sock.settimeout(5)
        errors, writes = [], {}
        def serve():
            try:
                command = 0
                for _ in range(6):
                    data, peer = sock.recvfrom(2048)
                    magic, version, op, seq, address, count, flags, status, reserved = REQUEST.unpack_from(data)
                    self.assertEqual((magic, version, flags, status, reserved), (MAGIC, 1, 0, 0, 0))
                    if op == 2:
                        writes[address] = struct.unpack_from('<I', data, 24)[0]
                        if address == 0x78:
                            command = writes[address]
                    response = RESPONSE.pack(MAGIC, 1, op | 128, seq, address, count, 0, 0, 0, 0)
                    if op == 1:
                        if address == 0x7c:
                            values = [(command & 0xffff0000) | (1 << 1)]
                        elif address == 0x80:
                            values = [0x12345678]
                        elif address == 0x84:
                            values = [0x00000002]
                        else:
                            values = [0]
                        response += struct.pack('<I', values[0])
                    sock.sendto(response, peer)
            except BaseException as exc:
                errors.append(exc)
        thread = threading.Thread(target=serve);thread.start()
        try:
            control = Control(port=sock.getsockname()[1], timeout=1)
            control.mailbox(0x0021, 1, (-125000) & 0xffffffff)
            self.assertEqual(writes[0x70], 1)
            self.assertEqual(writes[0x74], (-125000) & 0xffffffff)
            self.assertEqual(writes[0x78] & 0xffff, 0x0021)
            self.assertEqual(control.mailbox_sequence, writes[0x78] >> 16)
            thread.join(5)
            self.assertFalse(thread.is_alive())
            self.assertEqual(errors, [])
        finally:
            sock.close()

    def test_direction_flags(self):
        calls = []
        class FakeControl:
            def __init__(self, *args, **kwargs): pass
            def stop(self): pass
            def read(self, address, count=1): return [0]
            def write(self, address, value): calls.append((address, value))
        with mock.patch.object(stream_control, 'Control', FakeControl), \
             mock.patch.object(sys, 'argv', ['stream_control.py', 'configure', '--rx-only']):
            stream_control.main()
        ctrl_values = [value for address, value in calls if address == 0x0c]
        self.assertEqual(ctrl_values[-1] & (1 << 4), 1 << 4)
        calls.clear()
        with mock.patch.object(stream_control, 'Control', FakeControl), \
             mock.patch.object(sys, 'argv', ['stream_control.py', 'configure', '--tx-only']):
            stream_control.main()
        ctrl_values = [value for address, value in calls if address == 0x0c]
        self.assertEqual(ctrl_values[-1] & (1 << 5), 1 << 5)

    def test_mailbox_cli_nco_and_dsa_encoding(self):
        calls = []
        class FakeControl:
            def __init__(self, *args, **kwargs): pass
            def mailbox(self, opcode, arg0=0, arg1=0):
                calls.append((opcode, arg0, arg1))
                return {'opcode': opcode, 'r0': 0, 'r1': 0, 'error': 0}
        with mock.patch.object(stream_control, 'Control', FakeControl), \
             mock.patch.object(sys, 'argv', ['stream_control.py', 'nco', 'set', '1', '-125000']):
            stream_control.main()
        with mock.patch.object(stream_control, 'Control', FakeControl), \
             mock.patch.object(sys, 'argv', ['stream_control.py', 'dsa', 'set', '3', '270']):
            stream_control.main()
        self.assertEqual(calls, [(0x0021, 1, (-125000) & 0xffffffff), (0x0023, 3, 270)])


if __name__ == '__main__':
    unittest.main()
