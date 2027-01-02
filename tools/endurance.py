"""Finite, file-only wall-clock experiment. Run from the repository root with Python 3.12.

smoke builds the committed product plus the working harness and runs 60 seconds.
start pins only committed inputs and bootstraps a one-shot user LaunchAgent for
1/4/8/24/72 hours. status checks the latest job. After diagnosis, resume retries
the interrupted tier once, from zero. Never resumes recording or combines runs.
"""
import base64
from contextlib import closing
import fcntl
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tarfile
import tempfile
import time

from state import atomic, BRANCH, digest, encode, git, require

WORK = Path('.state/endurance').resolve()
FIXTURE = Path('.state/experiments/corpus/LibriSpeech/test-clean/6930/75918/6930-75918-0000.flac')
CLIP = '9ce35224156f071ab58eb7feb8a5ceae600f6f9f353da2a6cbf797b6b1ac8a23'
TIERS = [3600 * h for h in (1, 4, 8, 24, 72)]
HARNESS = ('tools/endurance.py', 'tools/state.py', 'App/Endurance/Replay.swift')
PINNED = ('Evaluate', 'clip.flac', 'endurance.py', 'state.py', 'Replay.swift')
DOMAIN = f'gui/{os.getuid()}'


def sha(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def read(path):
    return json.loads(path.read_bytes())


def exclusive(work):
    lock = (work / 'lock').open('a')
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        lock.close()
        raise ValueError('endurance job already active') from None
    return lock


def machine():
    def get(*args):
        return subprocess.check_output(args, text=True).strip()
    return dict(hardware=get('sysctl', '-n', 'hw.model'), os=get('sw_vers', '-buildVersion'),
                python=sys.version.split()[0], sqlite=sqlite3.sqlite_version)


def prepare(job, smoke):
    head = git('rev-parse', 'HEAD')
    require(git('branch', '--show-current') == BRANCH, 'unexpected branch')
    for path in HARNESS:
        data = Path(path).read_bytes()
        if not smoke:
            require(git('show', head+':'+path, raw=True) == data, 'uncommitted harness')
        atomic(job / Path(path).name, data)
    shutil.copyfile(FIXTURE, job / 'clip.flac')
    require(sha(job / 'clip.flac') == CLIP, 'unexpected development clip')
    with tempfile.TemporaryDirectory(dir=job) as tmp:
        src = Path(tmp)
        archive = git('archive', head, 'Package.swift', 'Package.resolved', 'Sources', 'Tests', raw=True)
        with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
            tar.extractall(src, filter='data')
        target = src / 'Sources/Evaluate'
        shutil.rmtree(target)
        target.mkdir()
        shutil.copyfile(job/'Replay.swift', target/'Replay.swift')
        cmd = ['swift', 'build', '--build-system', 'native', '--force-resolved-versions',
               '--product', 'Evaluate', '-c', 'release', '-j', '4']
        with (job / 'build.log').open('xb') as log:
            subprocess.run(cmd, cwd=src, stdout=log, stderr=log, check=True, timeout=900)
        shutil.copyfile(src/'.build/release/Evaluate', job/'Evaluate')
    for name in PINNED:
        (job / name).chmod(0o500 if name == 'Evaluate' else 0o400)
    plan = dict(head=head, tree=git('rev-parse', head+'^{tree}'), build=cmd, environment=machine(),
                sdk=subprocess.check_output(['xcrun','--show-sdk-version'], text=True).strip(),
                swift=subprocess.check_output(['swift','--version'], text=True).strip(),
                sha256={name:sha(job/name) for name in PINNED}, tiers=[60] if smoke else TIERS,
                source='file', locale='en-US', realtime=True, retain=False, ai=False)
    atomic(job/'plan.json', encode(plan))
    (job/'plan.json').chmod(0o400)
    print(json.dumps(plan, sort_keys=True), flush=True)


def check(job, plan):
    require(plan['sha256'] == {name:sha(job/name) for name in PINNED}, 'pinned input changed')
    require(plan['environment'] == machine(), 'host environment changed')


def processes(pid, parent):
    """Only record worker and system speech service counters. Services may be shared."""
    rows = subprocess.check_output(['/bin/ps','-A','-o','uid=,pid=,ppid=,rss=,%cpu=,time=,comm='],
                                   timeout=5, text=True, errors='replace')
    result = {'speechServices': []}
    for row in rows.splitlines():
        if len(fields := row.split(None, 6)) != 7:
            continue
        uid, child, owner, rss, cpu, used, path = fields
        info = dict(pid=int(child), rssBytes=int(rss)*1024, cpuPercent=float(cpu), cpuTime=used)
        if int(child) == pid:
            require(int(uid) == os.getuid() and int(owner) == parent and Path(path).name == 'Evaluate',
                    'worker ownership mismatch')
            result['worker'] = info
        elif path.startswith('/System/') and Path(path).name in {
                'corespeechd', 'corespeechd_system', 'localspeechrecognition', 'com.apple.siri.embeddedspeech'}:
            result['speechServices'].append(dict(service=Path(path).name, **info))
    return result


def database(run, final=False):
    path = run / 'store/library.sqlite3'
    meta = {}
    for name, file in [('dbBytes',path), ('walBytes',Path(str(path)+'-wal'))]:
        try:
            meta[name] = file.stat().st_size
        except FileNotFoundError:
            meta[name] = 0
    if not final and not meta['dbBytes']:
        return meta
    with closing(sqlite3.connect(path.as_uri()+'?mode=ro', uri=True, timeout=2)) as db:
        db.execute('BEGIN')
        if not final and not db.execute("SELECT 1 FROM sqlite_master WHERE name='capture_gaps'").fetchone():
            return meta
        units, last, minutes = db.execute('''SELECT count(*), coalesce(max(end_ns),0),
            count(DISTINCT start_ns / 60000000000) FROM transcript_units''').fetchone()
        gaps = db.execute('SELECT count(*) FROM capture_gaps').fetchone()[0]
        projections = db.execute("SELECT count(*) FROM search_documents WHERE kind='unit'").fetchone()[0]
        meta.update(units=units, latestFinalNS=last, minutes=minutes, gaps=gaps, indexed=projections)
        if final:
            require(db.execute("SELECT state,retention FROM sessions").fetchall() == [('saved',0)],
                    'not one saved text-only session')
            sources = db.execute('SELECT kind,start_ns,end_ns FROM source_intervals').fetchall()
            require(len(sources) == 1 and sources[0][:2] == ('external',0), 'unexpected epoch')
            meta['durationNS'] = sources[0][2]
            require(db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
                    and not db.execute('PRAGMA foreign_key_check').fetchone(), 'database integrity')
            require(not db.execute('''SELECT id FROM transcript_units EXCEPT
                SELECT entity_id FROM search_documents WHERE kind='unit' AND revision=entity_id''').fetchone(),
                    'missing index row')
            # FTS5 external-content integrity-check with rank=1 compares postings to documents.
            # Run against a snapshot so the independent monitor never writes to the product DB.
            with closing(sqlite3.connect(':memory:')) as copy:
                db.backup(copy)
                copy.execute("INSERT INTO search_fts(search_fts,rank) VALUES('integrity-check',1)")
            meta['integrity'] = 'sqlite+fk+fts5'
    return meta


def chunks(run, count):
    """Validate newly observed sealed chunks before normal text-only cleanup."""
    for folder in (run / 'store/Audio').glob('*'):
        while True:
            prefix = folder / f'{count:08d}'
            try:
                item = read(prefix.with_suffix('.json'))
                caf = prefix.with_suffix('.caf')
                require(item['sequence'] == count and item['startFrame'] == count*160000
                        and item['frames'] == 160000 and item['sampleRate'] == 16000 and item['channels'] == 1
                        and base64.b64decode(item['digest']).hex() == sha(caf), 'bad sealed chunk')
                count += 1
            except FileNotFoundError:   # not sealed yet, or deleted during successful finalization
                break
    return count


def validate(sample, seconds):
    require(sample['freeBytes'] > 2 << 30, 'low disk reserve')
    require(sample['uptime'] < seconds + 180, 'worker timeout')
    db = sample['db']
    require(db.get('gaps', 0) == 0 and db.get('units') == db.get('indexed'), 'gap or index lag')
    if 'native' in sample:
        n = sample['native']
        require(abs(n['awakeNS'] - n['sessionNS']) < 5_000_000_000, 'sleep interrupted replay')
        require(n['droppedBuffers'] == 0 and 0 <= n['queueDepth'] <= n['queueHighWater'] <= 128,
                'buffer loss or excess queue')
        require(n['sourceNS'] - db.get('latestFinalNS', 0) < 90_000_000_000, 'no durable final progress')
        require(n['sessionNS'] - n['sourceNS'] < 60_000_000_000, 'source stalled')
        require(n.get('maxFootprint',0) < 1 << 30, 'worker exceeded 1 GiB safety limit')
    if sample.get('exit') is not None:
        require(sample['exit'] == 0 and sample['uptime'] >= seconds, 'incomplete worker')
        require(sample['native']['idle'] == 1 and sample['native']['sessionNS'] >= seconds * 10**9
                and sample['native']['frames'] == seconds * 16000
                and sample['native']['sourceNS'] == db['durationNS'] == seconds * 10**9
                and db['minutes'] == seconds//60 and db['integrity'] == 'sqlite+fk+fts5'
                # Text-only cleanup can remove the final sealed pair before polling.
                and seconds//10-1 <= sample['observedSeals'] <= seconds//10
                and sample['audioFolders'] == 0, 'incomplete replay or cleanup')


def monitor(job, run, seconds, lock):
    require(shutil.disk_usage(run).free > (3 << 30) + seconds*140000, 'insufficient tier capacity')
    start = time.monotonic()
    count = peak = 0
    last = 0
    heartbeat = run/'heartbeat.jsonl'
    with (run/'worker.log').open('xb') as log, heartbeat.open('xb') as stream:
        worker = subprocess.Popen([job/'Evaluate', str(seconds)], cwd=run, stdout=log, stderr=log,
                                  pass_fds=(lock.fileno(),))
        try:
            atomic(run/'owner.json', encode(dict(uid=os.getuid(), supervisor=os.getpid(),
                   worker=worker.pid, started=time.time(), seconds=seconds, plan=sha(job/'plan.json'))))
            try:
                worker.wait(timeout=0.25)
            except subprocess.TimeoutExpired:
                pass
            while True:
                status = worker.poll()
                up = time.monotonic() - start
                sample = dict(utc=time.time(), uptime=up, exit=status, freeBytes=shutil.disk_usage(run).free)
                if status is None:
                    try:
                        sample.update(processes(worker.pid, os.getpid()))
                        require('worker' in sample, 'unobserved worker')
                    except ValueError:
                        if worker.poll() is not None:
                            continue   # ps raced process exit, take a fresh terminal sample.
                        raise
                    peak = max(peak, sample.get('worker', {}).get('rssBytes', 0))
                progress = run/'progress.json'
                if progress.is_file():
                    sample['native'] = read(progress)
                count = chunks(run, count)
                sample.update(db=database(run, final=status == 0), observedSeals=count, sampledPeakRSS=peak,
                              audioFolders=len(list((run/'store/Audio').glob('*'))))
                stream.write(encode(sample)+b'\n')
                stream.flush()
                os.fsync(stream.fileno())
                require(up-last < 45 and (up < 120 or progress.exists() and
                        time.time()-progress.stat().st_mtime < 30), 'heartbeat stalled')
                last = up
                validate(sample, seconds)
                if status is not None:
                    break
                try:
                    worker.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    pass
        finally:
            if worker.poll() is None:
                worker.kill()
                worker.wait()
    sample['heartbeatSHA256'] = sha(heartbeat)
    sample['sourceSHA256'] = sha(run/'development.caf')
    sample['planSHA256'] = sha(job/'plan.json')
    sample['summary'] = summarize(heartbeat, seconds)
    return sample


def summarize(path, seconds):
    """Reconcile monotonic samples and expose growth for review, without asserting leak freedom."""
    previous = -1
    final = False
    rows = 0
    maxima = {}
    first = last = None
    with path.open('rb') as stream:
        for line in stream:
            require(line.endswith(b'\n') and not final, 'truncated or concatenated heartbeat')
            row = json.loads(line)
            validate(row, seconds)
            require(previous < row['uptime'] < previous + 45, 'disconnected heartbeat')
            previous = row['uptime']
            final = row['exit'] is not None
            rows += 1
            proc = row.get('worker', {})
            if 'rssBytes' in proc:
                if first is None:
                    first = proc['rssBytes']
                last = proc['rssBytes']
            values = dict(sharedSpeechRSSBytes=sum(p['rssBytes'] for p in row.get('speechServices', [])),
                          workerCPUPercent=proc.get('cpuPercent',0), walBytes=row['db']['walBytes'],
                          thermal=row.get('native',{}).get('thermal',0))
            for key, value in values.items():
                maxima[key] = max(value, maxima.get(key,0))
    require(final and first is not None, 'missing terminal sample')
    return dict(samples=rows, maxima=maxima, rssChangeBytes=last-first)


def next_tier(job, plan):
    for seconds in plan['tiers']:
        attempts = sorted(job.glob(f'{seconds}-*'))
        if attempts and (attempts[-1]/'result.json').is_file():
            result = read(attempts[-1]/'result.json')
            require(result['heartbeatSHA256'] == sha(attempts[-1]/'heartbeat.jsonl')
                    and result['planSHA256'] == sha(job/'plan.json'), 'damaged previous tier')
            validate(result, seconds)
            require(result['summary'] == summarize(attempts[-1]/'heartbeat.jsonl', seconds),
                    'inconsistent previous tier')
            continue
        require(len(attempts) < 2, 'attempt limit reached')
        return seconds, len(attempts)+1
    return None


def execute(job, lock):
    plan = read(job/'plan.json')
    check(job, plan)
    while tier := next_tier(job, plan):
        seconds, attempt = tier
        run = job / f'{seconds}-{attempt}'
        run.mkdir()
        atomic(job/'state.json', encode(dict(state='running', run=run.name)))
        try:
            sample = monitor(job, run, seconds, lock)
            check(job, plan)
            atomic(run/'result.json', encode(sample))
            (run/'development.caf').unlink()
            print(json.dumps(sample, sort_keys=True), flush=True)
        except Exception as error:
            failure = f'{type(error).__name__}: {error}'
            atomic(job/'state.json', encode(dict(state='failed', run=run.name,
                   reason=failure, fingerprint=digest(failure.encode()))))
            raise
    atomic(job/'state.json', encode(dict(state='complete')))


def latest():
    name = read(WORK/'latest.json')['job']
    require(Path(name).name == name and name.startswith('replay-'), 'invalid job')
    return WORK/name


def launch(job):
    plan = read(job/'plan.json')
    check(job, plan)
    require(plan['tiers'] == TIERS and next_tier(job, plan), 'no pending tiers')
    label = f'org.soundlens.endurance.{os.getuid()}.{job.name}.{time.time_ns()}'
    plist = job/(label+'.plist')
    atomic(plist, plistlib.dumps(dict(Label=label, RunAtLoad=True, KeepAlive=False,
           WorkingDirectory=os.getcwd(), ProcessType='Background',
           ProgramArguments=[sys.executable, str(job/'endurance.py'), '_worker', sha(job/'plan.json')],
           StandardErrorPath=str(job/'supervisor.log'), StandardOutPath=str(job/'supervisor.log'))))
    atomic(job/'state.json', encode(dict(state='queued', label=label, submitted=time.time())))
    subprocess.run(['launchctl','bootstrap',DOMAIN,plist], check=True)
    print('Submitted', label, 'for', plan['head'])


def status(job):
    state = read(job/'state.json')
    print(job.name, read(job/'plan.json')['head'], state)
    if state['state'] == 'complete':
        plan = read(job/'plan.json')
        check(job, plan)
        require(next_tier(job, plan) is None, 'missing result')
    if state['state'] != 'running':
        return
    run = job/state['run']
    owner = read(run/'owner.json')
    with (run/'heartbeat.jsonl').open('rb') as f:
        f.seek(max(f.seek(0, 2)-8192, 0))
        sample = json.loads(f.read().splitlines()[-1])
    require(owner['uid'] == os.getuid() and owner['plan'] == sha(job/'plan.json')
            and 'worker' in processes(owner['worker'], owner['supervisor'])
            and 0 <= time.time()-sample['utc'] < 45, 'no active worker or stale heartbeat')
    print(json.dumps(dict(owner=owner, latest=sample), sort_keys=True))


def main():
    os.umask(0o077)
    WORK.mkdir(exist_ok=True, parents=True)
    command = sys.argv[1] if len(sys.argv) > 1 else 'status'
    if command == 'status':
        status(latest())
        return
    if command == '_worker':
        job = Path(__file__).resolve().parent
        require(job == latest() and sha(job/'plan.json') == sys.argv[2], 'unexpected job')
        with (WORK/'lock').open('a') as lock:
            # bootstrap returns to the submitter before its lock is released.
            fcntl.flock(lock, fcntl.LOCK_EX)
            require(read(job/'state.json')['state'] == 'queued', 'job already consumed')
            execute(job, lock)
        return
    require(command in ('start', 'resume', 'smoke'), __doc__)
    with exclusive(WORK) as lock:
        if command == 'resume':
            require(git('branch','--show-current') == BRANCH, 'unexpected branch')
            job = latest()
            state = read(job/'state.json')
            require(state['state'] != 'queued' or time.time()-state['submitted'] > 120,
                    'already queued')
            launch(job)
        else:
            if command == 'start' and (WORK/'latest.json').exists():
                state = read(latest()/'state.json')
                require(state['state'] != 'queued' or time.time()-state['submitted'] > 120,
                        'already queued')
            job = Path(tempfile.mkdtemp(prefix='smoke-' if command == 'smoke' else 'replay-', dir=WORK))
            prepare(job, command == 'smoke')
            if command == 'smoke':
                execute(job, lock)
            else:
                atomic(WORK/'latest.json', encode(dict(job=job.name)))
                launch(job)


if __name__ == '__main__':
    main()
