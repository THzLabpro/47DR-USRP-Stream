import pathlib
import random
import struct
import sys
import unittest
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / 'python'))
from protocol_simulator import RingModel, HEADER, STAT, MAGIC, VERSION, TX


class ModelTests(unittest.TestCase):
    def test_wire_sizes(self):
        self.assertEqual(HEADER.size, 32)
        self.assertEqual(STAT.size, 48)

    def test_wire_little_endian(self):
        data = HEADER.pack(MAGIC, VERSION, TX, 0, 2, 0x1234567890abcdef, 0x100000001, 1)
        self.assertEqual(data[:4], b'SG\x01\x01')
        self.assertEqual(data[8:16], bytes.fromhex('efcdab9078563412'))

    def test_wrap_exact_and_jitter(self):
        model = RingModel(32768, 0)
        rng = random.Random(47)
        expected = bytearray()
        packets = 0
        for _ in range(2000):
            n = rng.randrange(1, 1000)
            payload = bytes(rng.randrange(256) for _ in range(n*4))
            if len(payload) <= model.capacity-model.level:
                self.assertTrue(model.accept(packets, model.expected_sample, payload))
                packets += 1
                expected.extend(payload)
            if rng.random() < 0.8 and expected:
                take = min(len(expected)//4, rng.randrange(1, 1500))
                _, output = model.consume(take)
                self.assertEqual(output, expected[:take*4])
                del expected[:take*4]
        self.assertGreater(model.wraps, 50)
        self.assertEqual(model.underflow, 0)

    def test_preload(self):
        model = RingModel(32768, 16320)
        self.assertTrue(model.accept(0, 0, bytes(8160)))
        self.assertFalse(model.running)
        self.assertIsNone(model.consume(2040))
        model.accept(1, 2040, bytes(8160))
        self.assertTrue(model.running)

    def test_gap_zero_fill(self):
        model = RingModel(32768, 0)
        model.accept(0, 0, bytes([1])*8160)
        model.accept(2, 4080, bytes([3])*8160)
        self.assertEqual(model.seq_err, 1)
        self.assertEqual(model.consume(2040)[1], bytes([1])*8160)
        self.assertEqual(model.consume(2040)[1], bytes(8160))
        self.assertEqual(model.consume(2040)[1], bytes([3])*8160)

    def test_two_missing_packets(self):
        model = RingModel(65536, 0)
        model.accept(2, 4080, bytes(8160))
        self.assertEqual(model.seq_err, 2)

    def test_late_packet_is_dropped(self):
        model = RingModel(32768, 0)
        model.accept(1, 2040, bytes(8160))
        count = model.write_count
        self.assertFalse(model.accept(0, 0, bytes(8160)))
        self.assertEqual(model.write_count, count)
        self.assertEqual(model.seq_err, 2)

    def test_duplicate(self):
        model = RingModel(32768, 0)
        model.accept(0, 0, bytes(8160))
        self.assertFalse(model.accept(0, 0, bytes(8160)))
        self.assertEqual(model.seq_err, 1)

    def test_stop_on_gap(self):
        model = RingModel(32768, 0, True)
        self.assertFalse(model.accept(1, 2040, bytes(8160)))
        self.assertTrue(model.stopped)
        self.assertEqual(model.write_count, 0)

    def test_overflow_atomic_and_recovery(self):
        model = RingModel(16320, 0)
        model.accept(0, 0, bytes(8160))
        model.accept(1, 2040, bytes(8160))
        self.assertFalse(model.accept(2, 4080, bytes(8160)))
        self.assertEqual(model.overflow, 1)
        self.assertEqual(model.level, 16320)
        model.consume(2040)
        self.assertTrue(model.accept(2, 4080, bytes(8160)))

    def test_underflow_episode_and_recovery(self):
        model = RingModel(32768, 0)
        model.accept(0, 0, bytes(8160))
        model.consume(2040)
        self.assertEqual(model.consume(2040)[1], bytes(8160))
        model.consume(2040)
        self.assertEqual(model.underflow, 1)
        model.accept(1, 2040, bytes(8160))
        model.consume(2040)
        model.consume(2040)
        self.assertEqual(model.underflow, 2)

    def test_credit_conservation_and_64bit(self):
        model = RingModel(32768, 0)
        model.consumed = 2**40
        fields = STAT.unpack(model.credit(100))
        self.assertEqual(fields[5], 2**40)
        self.assertEqual(fields[6]+fields[7], model.capacity)

    def test_bad_length(self):
        model = RingModel(32768, 0)
        self.assertFalse(model.accept(0, 0, b'x'))
        self.assertFalse(model.accept(0, 0, bytes(8164)))
        self.assertEqual(model.level, 0)


if __name__ == '__main__':
    unittest.main(verbosity=2)
