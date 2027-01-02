# One-hour file replay

P6-HOUR observed a complete one-hour wall-clock replay on the integrated
pipeline from 1436e0d9e2f8a581c8f4285d9546f8ed9be808eb. The earlier
P6-SOAK commit records the supervisor and worker. On the first attempt the
pinned evaluator processed 3,600 s of local audio in 3,601.265 s. It saved
719 final units, with a final starting in every minute, no recorded gaps
and no remaining audio directories. Process peak RSS was 19,300,352 bytes.
The metric excludes Apple service processes. The evaluator reopens the
database and checks that a search for the first unit returns a hit.

Reproduce with the development corpus from Benchmarks/README.md and
`bash App/long.sh 3600 realtime`. The file repeats one licensed 3.505 s
utterance padded to 5 s. Apple determines result boundaries. The number
of finals does not establish per-utterance accuracy. P6-LONG separately
measured accelerated throughput. Neither trial exercises microphone
authorization, device changes, live tap buffer delivery, long pauses,
power loss, 24 h or 72 h operation. G10 remains open.

The per-user LaunchAgent selected the job once, then returned to idle.
Use `python3.12 tools/soak.py` to check the pinned run with its local
per-attempt log. No automatic audio capture is scheduled.

## P6-RUN on 1edc1004e9735248f411228508142a805a0a8bf1

The monitored file job uses a separate immutable release binary and
licensed development clip. It cannot capture from a device. One run
consists of one continuous session and one worker PID. The supervisor
samples progress, power, memory, queues, file seals, SQLite and FTS every
five seconds. The duration check uses the native session clock plus the
awake clock. The CPU and RSS of speech services can include unrelated work.

[One-hour replay](../../evidence/P6-RUN.json) finished in 3,600.688 s
of native session time with 57,600,000 frames, 719 finals, 719 index
rows, no reported gaps, no rejected buffers, no input retries and a peak
queue of 31/128. The independent monitor recorded 684 samples and saw
359 sealed chunks before cleanup. The last seal can be removed before
the next poll. The terminal audio folder count was zero. Integrity, FK
and FTS5 checks passed. Worker peak sampled RSS was 17,399,808 bytes.
Maximum sampled shared speech-service RSS was 150,913,024 bytes. Peak
WAL size was 4,177,712 bytes. Thermal state was nominal. These are
observations on a file evaluator and exclude the UI.

The first four-hour attempt stalled before producing its input file,
database or native progress. The worker used 0.06 CPU seconds over
24 samples. The independent watchdog stopped it at 120.588 seconds.
More than 120 GiB remained free. The failure fingerprint is
`a5506872a8932b0bd661949ffdc38c60b7a1ca8093f2ac837e53c4d217339903`.
No stack was available from that attempt, so the reason for the stall
is unresolved. The exact same pinned executable was restarted from zero
in 14400-2 with a new working directory. The second worker passed input
preparation and began producing durable finals. Do not add these attempts.

Run `python3.12 tools/endurance.py status` for the current job. Reconcile
a finished tier with `python3.12 tools/tier_report.py 1 --job replay-k8g0m_qb`
or `python3.12 tools/tier_report.py 4 --attempt 2 --job replay-k8g0m_qb`.
Subsequent 8, 24 and 72 h tiers run in sequence. A tier is incomplete
until its terminal report passes. Preserve every failed directory and
investigate before retrying. The supervisor limits each tier to two
attempts. No representative hardware or release gate is implied.

## Verified four-hour replay

[The second attempt](../../evidence/P6-FOUR.json) ran continuously for
14,402.006 s of session time, 14,407.821 s including preparation and teardown.
It used the same pinned evaluator and licensed fixture as the one-hour run.
It did not reuse frames, sessions or elapsed time from the stalled attempt.
The 2,740 independent samples cover one worker. All 230,400,000 source
frames reached the writer. The store contained 2,878 final units across
240 minutes, all indexed. The monitor saw 1,440 sealed chunks, zero gaps,
no dropped buffers, zero input retries and no remaining audio folders.
SQLite integrity, foreign keys, FTS5 consistency and source duration passed.

The queue peaked at 22 of 128 inputs. Peak sampled worker RSS was
16,285,696 bytes. Sampled RSS increased 10,092,544 bytes from the first
sample, including initialization. Maximum shared speech-service RSS was
125,960,192 bytes. Peak sampled worker CPU was 24.4%, peak WAL size was
4,194,192 bytes and thermal state was nominal. Process energy reached
43,780,294,618 nJ. These are file-worker measurements, with no inference
of leak freedom or whole-system energy. Hardware acceptance remains open.

Reconcile using `python3.12 tools/tier_report.py 4 --attempt 2 --job replay-k8g0m_qb`.
The eight-hour tier began in a new directory under the same plan.
