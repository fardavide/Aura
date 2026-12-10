# Shard iOS snapshots across two isolated runners

One hosted simulator ran all 84 snapshot tests in 22 minutes and 41 seconds of test execution.
That job took 34 minutes overall, including checkout, build, and simulator setup.
See the [single-runner snapshot job](https://github.com/fardavide/Aura/actions/runs/48374708486/job/148556163857).

Split whole suites across two macOS runners using the recorded suite durations. The initial
split assigns about 11 and 12 minutes of test execution. Each runner builds independently and
executes its suites serially on its own pinned iPhone 17 simulator. Keeping suites intact
preserves their rendering setup and keeps the split deterministic as tests are added.

Both runners enumerate the snapshot target. Each verifies that its assigned tests passed and
publishes the executed test identifiers. The required `Snapshot tests (iOS)` check passes only
when both runners succeed and their combined results cover the full inventory exactly once.
Each runner uploads its own diff report and result bundle on failure.

Compare hosted elapsed time with the single-runner job before judging the speedup. Queue,
checkout, simulator setup, and build time still contribute to the required check. Building on
both runners also increases total macOS work.
