import ctypes as C
import pathlib
import subprocess
import sys
import threading
import time
import unittest
import numpy as np

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'host/python'))
from usrp47dr import Block, Config, Stats, Stream, load_library


class PythonTests(unittest.TestCase):
    def test_abi_sizes(self):
        self.assertEqual(C.sizeof(Config), 72)
        self.assertEqual(C.sizeof(Block), 32)
        self.assertEqual(C.sizeof(Stats), 128)

    def test_custom_allocator(self):
        lib = load_library()
        crt = C.CDLL('msvcrt')
        crt._aligned_malloc.argtypes, crt._aligned_malloc.restype = [C.c_size_t, C.c_size_t], C.c_void_p
        crt._aligned_free.argtypes = [C.c_void_p]
        allocated, freed = [], []
        @C.CFUNCTYPE(C.c_void_p, C.c_size_t, C.c_size_t, C.c_void_p)
        def alloc(size, alignment, context):
            p = crt._aligned_malloc(size, alignment)
            allocated.append(p)
            return p
        @C.CFUNCTYPE(None, C.c_void_p, C.c_void_p)
        def free(pointer, context):
            freed.append(pointer)
            crt._aligned_free(pointer)
        config, handle = Config(), C.c_void_p()
        lib.u47_default_config(C.byref(config))
        config.peer_port, config.queue_blocks = 19991, 8
        config.custom_alloc, config.custom_free = C.cast(alloc, C.c_void_p), C.cast(free, C.c_void_p)
        self.assertEqual(lib.u47_open(C.byref(config), C.byref(handle)), 0)
        lib.u47_close(handle)
        self.assertEqual(len(allocated), 2)
        self.assertEqual(set(allocated), set(freed))
        self.assertTrue(all(p % 64 == 0 for p in allocated))

    def test_numpy_zero_copy_and_queue_wrap(self):
        np.testing.assert_array_equal(np.zeros(1), np.zeros(1))
        simulator = subprocess.Popen([sys.executable, str(ROOT/'host/python/protocol_simulator.py'),
            '--port', '19103', '--watermark', '8160', '--seconds', '20'],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        try:
            self.assertIn('"ready": true', simulator.stdout.readline())
            with Stream(port=19103, queue_blocks=8) as stream:
                for index in range(200):
                    with stream.tx_block() as (data, seq):
                        self.assertEqual(data.ctypes.data % 64, 0)
                        self.assertTrue(data.flags.c_contiguous)
                        data.view(np.uint32).reshape(-1)[:] = np.arange(seq, seq+2040, dtype=np.uint32)
                    with stream.rx_block() as (data, seq, status):
                        self.assertEqual(seq, index*2040)
                        self.assertEqual(status, 0)
                        np.testing.assert_array_equal(data.view(np.uint32).reshape(-1), np.arange(seq, seq+2040, dtype=np.uint32))
                self.assertEqual(stream.stats()['host_queue_drops'], 0)
            simulator.wait(5)
            self.assertEqual(simulator.returncode, 0)
        finally:
            if simulator.poll() is None:
                simulator.terminate()
                simulator.wait(5)
            simulator.stdout.close()


if __name__ == '__main__':
    unittest.main(verbosity=2)
