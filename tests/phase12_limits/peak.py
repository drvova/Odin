#!/usr/bin/env python3
"""Runs a command and appends how much memory it took at most, and how long it took, to a file.

    peak.py <file> <command...>     "<exit code> <MB> <seconds>"; the exit code of a command that a signal ended is negative
"""
import subprocess
import sys
import time

start = time.monotonic()
p = subprocess.Popen(sys.argv[2:])
if sys.platform == "win32":
    import ctypes
    from ctypes import wintypes

    class Counters(ctypes.Structure):
        _fields_ = [("cb", wintypes.DWORD), ("faults", wintypes.DWORD)] + [(f"m{i}", ctypes.c_size_t) for i in range(8)]

    p.wait()
    c = Counters()
    c.cb = ctypes.sizeof(c)
    get = ctypes.WinDLL("psapi").GetProcessMemoryInfo
    get.argtypes = [wintypes.HANDLE, ctypes.POINTER(Counters), wintypes.DWORD]
    if not get(int(p._handle), ctypes.byref(c), c.cb):
        sys.exit("peak.py: GetProcessMemoryInfo failed")
    peak = c.m0  # PeakWorkingSetSize
else:
    import resource

    p.wait()
    peak = resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss * (1 if sys.platform == "darwin" else 1024)
with open(sys.argv[1], "a") as f:
    f.write(f"{p.returncode} {-(-peak >> 20)} {time.monotonic() - start:.2f}\n")
