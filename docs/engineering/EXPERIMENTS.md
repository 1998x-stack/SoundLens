# Experiment record

## P0-JOURNAL

Run `python3 -m unittest -v tools.test_state`. Disposable repositories test
interruption between commit and journal update, evidence mutation, corruption,
lock contention, dependencies, cancellation, preservation of foreign changes,
retry limits and push verification against a local bare remote.
See [captured results](../../evidence/P0-JOURNAL.json). This exercise does
not test product storage or power loss on physical hardware.
