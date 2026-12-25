"""ctypes interface. NumPy views borrow a block until its context exits."""
from contextlib import contextmanager
import ctypes as C
from pathlib import Path
import time
import numpy as np


class Config(C.Structure):
    _fields_ = [('struct_bytes', C.c_uint32), ('abi', C.c_uint32), ('peer_ip', C.c_char_p),
                ('peer_port', C.c_uint16), ('local_port', C.c_uint16), ('queue_blocks', C.c_uint32),
                ('socket_bytes', C.c_uint32), ('target_buffer_bytes', C.c_uint64),
                ('tx_cpu', C.c_int32), ('rx_cpu', C.c_int32), ('custom_alloc', C.c_void_p),
                ('custom_free', C.c_void_p), ('allocator_context', C.c_void_p)]


class Block(C.Structure):
    _fields_ = [('data', C.c_void_p), ('sample_seq', C.c_uint64), ('nsamples', C.c_uint32),
                ('status', C.c_uint32), ('capacity_samples', C.c_uint32), ('reserved', C.c_uint32)]


class Stats(C.Structure):
    _fields_ = [(n, C.c_uint64) for n in ('tx_packets', 'rx_packets', 'tx_samples', 'rx_samples',
                 'host_queue_drops', 'rx_sequence_gaps', 'malformed_packets', 'consumed_samples',
                 'ddr_free_bytes', 'ddr_level_bytes', 'tx_queue_blocks', 'rx_queue_blocks')]
    _fields_ += [(n, C.c_uint32) for n in ('underflow_cnt', 'overflow_cnt', 'seq_err_cnt', 'status')]
    _fields_ += [(n, C.c_int32) for n in ('actual_send_buffer', 'actual_receive_buffer', 'last_socket_error')]
    _fields_ += [('reserved', C.c_uint32)]


def load_library(path=None):
    path = Path(path) if path else Path(__file__).resolve().parents[2] / 'build/host/usrp47dr_stream.dll'
    lib = C.CDLL(str(path))
    for name, arguments, result in [
        ('u47_default_config', [C.POINTER(Config)], None),
        ('u47_open', [C.POINTER(Config), C.POINTER(C.c_void_p)], C.c_int),
        ('u47_open_paced', [C.POINTER(Config), C.POINTER(C.c_void_p), C.c_int, C.c_double], C.c_int),
        ('u47_close', [C.c_void_p], None),
        ('u47_acquire_tx_block', [C.c_void_p, C.POINTER(Block)], C.c_int),
        ('u47_commit_tx_block', [C.c_void_p, C.POINTER(Block)], C.c_int),
        ('u47_acquire_rx_block', [C.c_void_p, C.POINTER(Block)], C.c_int),
        ('u47_release_rx_block', [C.c_void_p], C.c_int),
        ('u47_get_stats', [C.c_void_p, C.POINTER(Stats)], C.c_int)]:
        function = getattr(lib, name)
        function.argtypes, function.restype = arguments, result
    return lib


class Stream:
    def __init__(self, peer='127.0.0.1', port=9102, queue_blocks=4096, target_bytes=128 << 20, library=None,
                 *, wide=False, tx_gbps=-1):
        self.lib = load_library(library)
        config = Config()
        self.lib.u47_default_config(C.byref(config))
        self._peer = peer.encode('ascii')
        config.peer_ip, config.peer_port = self._peer, port
        config.queue_blocks, config.target_buffer_bytes = queue_blocks, target_bytes
        self.handle = C.c_void_p()
        result = self.lib.u47_open_paced(C.byref(config), C.byref(self.handle), int(wide), tx_gbps)
        if result:
            raise OSError(f'u47_open returned {result}')

    def _acquire(self, name, timeout):
        if not self.handle:
            raise RuntimeError('stream closed')
        deadline = time.monotonic()+timeout
        block = Block()
        while True:
            result = getattr(self.lib, name)(self.handle, C.byref(block))
            if result == 0:
                return block
            if result != 1:
                raise RuntimeError(f'{name} returned {result}')
            if time.monotonic() >= deadline:
                raise TimeoutError(name)
            time.sleep(0.0001)

    @contextmanager
    def tx_block(self, nsamples=2040, timeout=5):
        if not 8 <= nsamples <= 2040 or nsamples % 8:
            raise ValueError('nsamples must be a multiple of 8 in 8..2040')
        block = self._acquire('u47_acquire_tx_block', timeout)
        block.nsamples = nsamples
        array = np.ctypeslib.as_array((C.c_int16*(nsamples*2)).from_address(block.data)).reshape(nsamples, 2)
        try:
            yield array, int(block.sample_seq)
        except BaseException:
            # No cancellation operation in ABI v1. End the session on producer failure.
            self.close()
            raise
        else:
            result = self.lib.u47_commit_tx_block(self.handle, C.byref(block))
            if result:
                raise RuntimeError(f'commit returned {result}')

    @contextmanager
    def rx_block(self, timeout=5):
        block = self._acquire('u47_acquire_rx_block', timeout)
        array = np.ctypeslib.as_array((C.c_int16*(block.nsamples*2)).from_address(block.data)).reshape(block.nsamples, 2)
        try:
            yield array, int(block.sample_seq), int(block.status)
        finally:
            self.lib.u47_release_rx_block(self.handle)

    def stats(self):
        if not self.handle:
            raise RuntimeError('stream closed')
        value = Stats()
        self.lib.u47_get_stats(self.handle, C.byref(value))
        return {name: getattr(value, name) for name, _ in Stats._fields_}

    def close(self):
        if getattr(self, 'handle', None):
            self.lib.u47_close(self.handle)
            self.handle = C.c_void_p()

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()
