"""Thread pools for the test runners. A runner alone has its own number of workers. When
run_all.py starts all runners side by side, they share one count of slots (the threads of the
PC): each job waits for a slot. So a runner with few jobs left does not leave threads idle, and
the PC never has more jobs than threads.
"""
import concurrent.futures
import contextlib
import ctypes
import os

NAME = os.environ.get("TEST_SLOTS")         # a semaphore of Windows, made by run_all.py
_kernel = ctypes.WinDLL("kernel32", use_last_error=True)
_kernel.CreateSemaphoreW.restype = _kernel.OpenSemaphoreW.restype = ctypes.c_void_p
_kernel.WaitForSingleObject.argtypes = [ctypes.c_void_p, ctypes.c_uint32]
_kernel.ReleaseSemaphore.argtypes = [ctypes.c_void_p, ctypes.c_long, ctypes.c_void_p]
_handle = _kernel.OpenSemaphoreW(0x100002, False, NAME) if NAME else None    # wait and release
if NAME and not _handle:
    raise OSError("no semaphore %s: start the runners with run_all.py" % NAME)


def create(name, count):
    """For run_all.py. The semaphore exists until this process ends."""
    if not _kernel.CreateSemaphoreW(None, count, count, name):
        raise ctypes.WinError(ctypes.get_last_error())


@contextlib.contextmanager
def slot():
    """Do not use it inside another slot: all slots could wait for each other."""
    if _handle:
        _kernel.WaitForSingleObject(_handle, 0xFFFFFFFF)
    try:
        yield
    finally:
        if _handle:
            _kernel.ReleaseSemaphore(_handle, 1, None)


class Pool(concurrent.futures.ThreadPoolExecutor):
    """A ThreadPoolExecutor where each job needs a slot."""

    def __init__(self, workers):
        super().__init__(os.cpu_count() if NAME else workers)

    def submit(self, function, *args, **kwargs):
        def job():
            with slot():
                return function(*args, **kwargs)
        return super().submit(job)
