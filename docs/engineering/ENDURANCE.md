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
