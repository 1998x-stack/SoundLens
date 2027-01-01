# Acceptance execution

Run `python3 tools/audit.py` from a checkout with the baseline commit available.
Use `--matrix` for the joined requirement, ADR, specification, fixture,
procedure, assertions, code, runner and evidence links. Use `--release` to
reject incomplete traceability. This checks G11 inputs only. All twelve
release decisions still require review. Run `python3 -m unittest tools.test_audit`
for fault cases against disposable copies.

The TSV defines executable assertions for recorded observations. Each row
is an independent test. Begin with an isolated temporary library and default
settings unless specified. Use a real Apple Silicon Mac for native behavior.
Use authorized material and installed assets. Keep audio, text, keys, machine
identifiers and private traces local. Use test providers with synthetic input
for fault injection. Do not count an injected response as a live model evaluation.
If an external prerequisite is missing, record the blocker.

L120 uses 120 minutes of authorized material with an identifiable phrase per
section. Press N at minutes 30, 60 and 90. Enter T at minutes 5, 25, 45, 65,
85 and 105 for ten seconds each. Use different spoken phrases for thoughts.
Record expected phrases and timestamps locally before capture. Check all
four sections and six thoughts independently. Gap accounting includes time
spent on the microphone when external playback cannot pause.

Run the procedure, collect the specified artifact and report observations as
a JSON object with `test` and `observed`. The latter maps every expected key to
the measured value of the same JSON type. For a `max` bound supply the
actual nonnegative measurement. Derive boolean comparisons from retained
raw measurements. Numeric proposals in spec 09 remain subject to
calibration. Run `python3 tools/audit.py --check path/to/report.json` to
compare one run without changing status. A match only establishes agreement
with the assertions. Hardware, provenance, completeness and authorization
need independent review.

The result index is keyed by T-ID. Each entry has `status` and mappings named
`code`, `runner` and `evidence` from repository-relative paths to lowercase
SHA-256 digests. A runner is the actual test source or executed procedure.
A sanitized evidence file includes the observations, matching test and status,
plus nonempty strings for `command`, `environment`, `reviewer` and `artifact`
describing the reviewed artifact. Include its lowercase `artifactSHA256`
and the test’s `caseSHA256` from the matrix. Record failed attempts with
a reason. BLOCKED requires a reason and NOT APPLICABLE also requires an explicit
exclusion decision for the optional capability. Refresh results after code,
runner or artifact changes. Keep partial probe outputs separate from completed
acceptance results.

## Baseline review

The 32 accepted ADRs include 17 recovered summaries. Commit 3ff8cdb has 92
one-to-one IDs and 92 generic procedures. Its four SQLite subset checks do
not validate the supplemental schema, GRDB or restoration. The baseline status
columns remain historical. The original interview export added in a2a55a2
does not amend the accepted specifications.

The 15 resolutions in spec 15 govern the overlap between earlier and later
decisions. In particular S03 lifts the S02 speaker cleanup dependency, S05
disables the S01 auxiliary by default, A01 requires exclusive sources across
P04 logical continuity and K04 scopes historical recall under D02. D02 requires
independent thoughts to survive deletion of associated external material.
The candidate session cascade in spec 06 needs an explicit deletion policy
and a regression case before adoption. Spec 02 cites a 150 ms P06 shortcut
target absent from the recovered P06. E03 and spec 10 propose 100 ms P95.
Keep both references visible pending calibration and approval. Neither is
an observed result.

The audit checks the baseline mapping, local Markdown links, referenced IDs,
phase order, gate inventory and result integrity. Semantic contradictions
and evidence authenticity require review. New acceptance clauses need a
deliberate baseline update. Empty links identify unimplemented or unverified
work.

## Reviewing release evidence

`artifact` in a completed report is the repository-relative path to the
sanitized raw run. The audit verifies its hash separately from the report.
Never commit sensitive logs or private inputs. Each matrix entry may also
list preflight commands and output hashes. A preflight association alone
does not change an acceptance decision.

Run `python3 tools/gates.py --status` to review the mandatory gate inventory.
Run `python3 tools/gates.py` for a failing exit on any missing gate or
incomplete traceability. A passing gate requires command, environment,
reviewer, artifact path and SHA-256. All twelve gates are mandatory. An
optional capability can have an approved exclusion within a gate.

For a PASS, the artifact must contain a single successful run of the
reported command. Emit one JSON line with the test ID and observations
per case. The checker compares the raw observations to the reviewed
report, including JSON types. T-D01-1 through T-D01-3, T-D02-4 and the
three T-K03 cases exercise the Swift preflight store with synthetic rows.
The evidence covers the specified storage assertions only. Re-run them
against the integrated store before product acceptance. Neither a complete
application nor a labeled retrieval benchmark was used.
