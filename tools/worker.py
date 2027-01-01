"""Bounded user LaunchAgent for local regression jobs. No capture, Git writes or model calls."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import time

from state import ROOT, atomic, encode, git, BRANCH, require

LABEL = 'org.soundlens.regression.' + str(os.getuid())
DOMAIN = f'gui/{os.getuid()}'
PLIST = Path.home() / 'Library/LaunchAgents' / (LABEL+'.plist')
WORK = ROOT / 'worker'
COMMANDS = {
    'portable': [sys.executable, 'tools/preflight.py'],
    'scale': [sys.executable, 'Preflight/SQL/scale.py'],
    'soak': ['.build/work/debug/Evaluate', '--long', '3600', 'realtime'],
    'native': ['/usr/bin/xcrun', 'swift', 'test', '--build-system', 'native', '--scratch-path', '.build/work', '--force-resolved-versions'],
}

def queue(job):
    require(job in COMMANDS, 'unknown job')
    sha = git('rev-parse', 'HEAD')
    path = WORK / f'{sha}-{job}.json'
    require(not path.exists(), 'already scheduled for this commit')
    item = dict(head=sha, job=job, attempts=0, state='queued')
    if job == 'soak':
        require(not git('status','--porcelain','--','Sources','Package.*'), 'dirty product')
        item['binary'] = hashlib.sha256(Path(COMMANDS[job][0]).read_bytes()).hexdigest()
    atomic(path, encode(item))

def supervise():
    with (WORK / 'lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for path in sorted(WORK.glob('*.json')):
            item = json.loads(path.read_text())
            if item['state'] not in ['queued', 'running']:
                continue
            if item['job'] == 'soak':
                binary = Path(COMMANDS['soak'][0])
                if (not binary.is_file() or hashlib.sha256(binary.read_bytes()).hexdigest() != item['binary']
                        or git('branch','--show-current') != BRANCH):
                    item.update(state='blocked', reason='pinned executable or branch changed')
                    atomic(path, encode(item))
                    continue
            elif (git('branch', '--show-current') != BRANCH or git('rev-parse','HEAD') != item['head']
                    or git('status','--porcelain','--','Preflight','docs','tools/preflight.py','tools/audit.py')
                    or (item['job']=='native' and git('status','--porcelain','--','Sources','Tests','Package.*'))):
                continue
            if item['attempts'] >= 3:
                item['state'] = 'blocked'
                atomic(path, encode(item))
                continue
            item.update(state='running', attempts=item['attempts']+1, supervisor=os.getpid())
            atomic(path, encode(item))
            log = path.with_suffix(f".{item['attempts']}.log")
            with log.open('ab') as stream:
                proc = subprocess.Popen(COMMANDS[item['job']], stdout=stream, stderr=stream,
                                        pass_fds=(lock.fileno(),))
                item.update(worker=proc.pid, started=time.time())
                atomic(path, encode(item))
                try:
                    status = proc.wait(timeout=4500 if item['job'] == 'soak' else 1800)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
                    status = 124
                stream.flush()
                os.fsync(stream.fileno())
            item.update(state='passed' if status == 0 else 'failed', exit=status, ended=time.time())
            atomic(path, encode(item))

if __name__ == '__main__':
    os.umask(0o077)
    WORK.mkdir(exist_ok=True, parents=True)
    mode = sys.argv[1]
    if mode == 'run':
        supervise()
    elif mode == 'install':
        require(not PLIST.exists(), 'agent already installed')
        atomic(PLIST, plistlib.dumps(dict(Label=LABEL, RunAtLoad=True, StartInterval=180,
            WorkingDirectory=os.getcwd(), ProgramArguments=[sys.executable, str(Path(__file__).resolve()), 'run'],
            StandardErrorPath=str((WORK/'supervisor.log').resolve()), ProcessType='Background')))
        subprocess.run(['launchctl','bootstrap',DOMAIN,PLIST], check=True)
    elif mode == 'remove':
        subprocess.run(['launchctl','bootout',DOMAIN,PLIST], check=True)
        PLIST.unlink()
    elif mode == 'queue':
        queue(sys.argv[2])
    elif mode == 'status':
        for path in sorted(WORK.glob('*.json')):
            print(path.read_text())
    else:
        sys.exit('install | queue {portable,scale,native,soak} | run | status | remove')
