# Test doubles: one shared `TestDoubles` target, every double a `FakeXxx`
All handwritten doubles live in a single **`TestDoubles` package target** (`Tests/TestDoubles`, one
public fake per file), exported as a **test-only library product** — linked by every package test
target and by the app-hosted `AuraTests`, and deliberately not part of the `AuraKit` product, so it
never reaches the app (same rule as `swift-snapshot-testing`). This replaced a zoo of per-file private
doubles (`Stub…`, `No…`, `Empty…`, `Counting…`, `Recording…`, three copies of `FakeHttpClient`): one
configurable `FakeXxx` per protocol — constructor-configured, with invocation tracking only where a
test asserts on it (`fetchCount`, `queriedRanges`, `lastRequest`) — replaces all its variants. One
shared target was chosen over per-feature fixtures modules (the Gradle `testFixtures` shape) because
the fakes are tiny and a solo project doesn't need five more targets. Exception: a fake for an
**internal** protocol (`FakePreviewScrubber` for the Timeline scrubber) stays private in the owning
test target — the shared target can't see the protocol.
