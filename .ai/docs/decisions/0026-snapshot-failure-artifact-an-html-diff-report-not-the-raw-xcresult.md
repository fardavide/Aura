# Snapshot failure artifact: an HTML diff report, not the raw `.xcresult`
A red snapshot job used to upload the whole `TestResults.xcresult` — ~60 MB of hundreds of opaque
files, useless to eyeball. Instead the CI now uploads a small **self-contained HTML report** showing
only the screens that didn't match: expected (baseline) vs actual (this run) side by side, plus an
in-browser **difference blend** (`mix-blend-mode: difference` over black, so only changed pixels light
up) with an amplify toggle. It reads without Xcode, and across the whole matrix a reviewer sees at a
glance which device/orientation/scheme drifted. Mechanism: `swift-snapshot-testing` writes the
freshly-rendered image on a mismatch to `$SNAPSHOT_ARTIFACTS/<Suite>/<name>.png` — by default a
per-run temp dir **inside the simulator's data container** (effectively unreachable). `SnapshotSupport`
pins `SNAPSHOT_ARTIFACTS` to `AuraTests/__SnapshotFailures__/` (derived from the test's `#filePath`, so
it's correct on any machine, and only if the caller hasn't already set it), which mirrors the
`__Snapshots__/<Suite>/<name>.png` baseline layout **at the same relative path** — so pairing
expected↔actual is a path swap, no `.xcresult` parsing and no attachment-name guessing. A dependency-free
`.github/scripts/snapshot-report.py` builds the report from those two folders; the failures folder is
gitignored. This is also a local DX win: a failing run now leaves a tidy folder of exactly what rendered,
beside the baselines. It handles a brand-new snapshot (no baseline) and the no-mismatch case (build/crash,
not a pixel diff) gracefully. The `.xcresult` is no longer uploaded; deep-log debugging falls back to the
job log or re-running locally.
