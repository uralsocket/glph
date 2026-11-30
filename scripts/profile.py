#!/usr/bin/env python3
"""Read-only, short process sample. WindowServer is shared by the entire desktop."""
import argparse
import json
import pathlib
import statistics
import subprocess
import time
import ctypes

class RUsage(ctypes.Structure):
    _fields_ = [('uuid', ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in [
        'user', 'system', 'idleWakeups', 'interruptWakeups', 'pageins', 'wired', 'resident',
        'footprint', 'start', 'exit', 'childUser', 'childSystem', 'childIdle', 'childInterrupt',
        'childPageins', 'childElapsed', 'diskRead', 'diskWrite']]

libproc = ctypes.CDLL('/usr/lib/libproc.dylib', use_errno=True)
libproc.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_void_p]
libproc.proc_pid_rusage.restype = ctypes.c_int
class Timebase(ctypes.Structure):
    _fields_ = [('numer', ctypes.c_uint32), ('denom', ctypes.c_uint32)]
timebase = Timebase()
ctypes.CDLL('/usr/lib/libSystem.B.dylib').mach_timebase_info(ctypes.byref(timebase))
ticks_to_ns = timebase.numer / timebase.denom

def counters(pid):
    data = RUsage()
    if libproc.proc_pid_rusage(pid, 2, ctypes.byref(data)):
        return None
    return dict(cpuNanoseconds=round((data.user + data.system) * ticks_to_ns), idleWakeups=data.idleWakeups,
                interruptWakeups=data.interruptWakeups, footprintMiB=data.footprint / 1024**2)

p = argparse.ArgumentParser()
p.add_argument('--label', required=True)
p.add_argument('--seconds', type=int, default=12)
p.add_argument('--output', required=True)
a = p.parse_args()
samples = []
first = {}
last = {}
started = time.monotonic()
for _ in range(a.seconds):
    processes = []
    for line in subprocess.check_output(['ps', '-axo', 'pid,pcpu,rss,comm'], text=True).splitlines()[1:]:
        parts = line.strip().split(None, 3)
        if len(parts) == 4 and ((parts[3].endswith('/Orbiterm') or parts[3].endswith('/glph')) or parts[3].endswith('/WindowServer')):
            pid = int(parts[0])
            reading = counters(pid)
            if reading:
                now = time.monotonic()
                first.setdefault(pid, (now, reading))
                last[pid] = (now, reading)
            processes.append(dict(pid=pid, cpuPercent=float(parts[1]), rssMiB=round(int(parts[2])/1024, 1), process=parts[3].rsplit('/', 1)[-1], counters=reading))
    samples.append(dict(time=time.time(), processes=processes))
    time.sleep(1)
summary = {}
for name in ['Orbiterm', 'glph', 'WindowServer']:
    rows = [r for s in samples for r in s['processes'] if r['process'] == name]
    if rows:
        summary[name] = dict(cpuPercentMean=round(statistics.mean(r['cpuPercent'] for r in rows), 2), rssMiBLast=rows[-1]['rssMiB'])
        pid = rows[-1]['pid']
        if pid in first and last[pid][0] > first[pid][0]:
            t0, c0 = first[pid]; t1, c1 = last[pid]
            summary[name].update(cpuPercentFromCounters=round((c1['cpuNanoseconds'] - c0['cpuNanoseconds']) / 1e9 / (t1-t0) * 100, 3),
                                 idleWakeupsPerSecond=round((c1['idleWakeups']-c0['idleWakeups'])/(t1-t0), 2),
                                 interruptWakeupsPerSecond=round((c1['interruptWakeups']-c0['interruptWakeups'])/(t1-t0), 2),
                                 footprintMiBLast=round(c1['footprintMiB'], 1), elapsedSeconds=round(t1-t0, 2))
report = dict(label=a.label, seconds=a.seconds, summary=summary, samples=samples,
              machTimebase=dict(numer=timebase.numer, denom=timebase.denom),
              note='CPU from libproc cumulative counters is measured over the sample interval; 100% = one CPU core. ps CPU is approximate. WindowServer includes all apps and remote display activity. This is not an energy measurement.')
pathlib.Path(a.output).write_text(json.dumps(report, indent=2))
print(json.dumps(summary, indent=2))
