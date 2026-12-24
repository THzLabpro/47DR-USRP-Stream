import pathlib
import socket
import struct
import sys
import threading
import unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]/'python'))
from stream_control import Control, REQUEST, RESPONSE, MAGIC


class ControlTests(unittest.TestCase):
    def test_wire_sizes(self):
        self.assertEqual(REQUEST.size, 24)
        self.assertEqual(RESPONSE.size, 24)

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


if __name__ == '__main__':
    unittest.main()
