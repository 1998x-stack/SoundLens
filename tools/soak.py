"""Check a pinned hour of file-only wall-clock replay without exposing private logs."""
import json
import os
import re
import sys
from pathlib import Path

from state import require
from worker import WORK

path = sorted(WORK.glob('*-soak.json'), key=lambda item: item.stat().st_mtime)[-1]
job = json.loads(path.read_bytes())
require(job['job'] == 'soak', 'unexpected job')
print('input commit', job['head'], 'binary SHA-256', job['binary'], 'attempt', job['attempts'])
if sys.argv[1:] == ['--running']:
    require(job['state'] == 'running', 'job is not running')
    for role in ('supervisor', 'worker'):
        os.kill(job[role], 0)
        print(role, job[role], 'alive')
else:
    require(job['state'] == 'passed' and job['exit'] == 0, 'wall-clock result unavailable')
    data = path.with_suffix(f".{job['attempts']}.log").read_text().splitlines()
    require(len(data) == 2 and re.fullmatch(
        r'sourceSeconds=3600 realtime=true elapsedSeconds=([0-9.]+) RTF=[0-9.]+ peakRSSBytes=\d+',data[0])
        and re.fullmatch(r'finals=\d+ minutesWithFinalStart=60 gaps=0 remainingAudioFolders=0 state=saved durationNS=3600000000000',data[1]),
        'unexpected measurements')
    require(job['ended'] - job['started'] >= 3600 and float(data[0].split()[2].split('=')[1]) >= 3600,
            'not a complete wall-clock hour')
    print(*data, sep='\n')
