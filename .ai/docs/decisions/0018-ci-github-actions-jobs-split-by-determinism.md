# CI: GitHub Actions, jobs split by determinism
The proposed toolchain migration runs CI on **GitHub-hosted `xcode-27`** (Apple Silicon).
Each job selects Xcode 27.0 build 27A266a explicitly and fails if it is missing or mismatched.
The image default and newest installed Xcode are not accepted substitutes. The existing
Xcode 26.6 gate remains on main until the migration is reviewed and lands.
The workflow is **four jobs split by how deterministic each check is**, so a fragile check can't mask a
solid one and the failing signal is precise:
- **Unit tests** — the package suite via `swift test` on the macOS host. Fast, simulator-free, the
  documented local path. The `Aura` scheme deliberately does **not** list the package's test targets as
  testables, so the package tests are driven through SwiftPM, not the app scheme.
- **Build (×2)** — `xcodebuild build` for `generic/platform=iOS Simulator` and `…/macOS`. Multiplatform
  must compile both ways; these also cover the iOS-only `#if os(iOS)` slice that the host-only unit run
  can't. Separate runners sidestep the per-user process limit that back-to-back local builds hit. Built
  **unsigned** (`CODE_SIGNING_ALLOWED=NO`) — a compile-check needs no signed binary and the runner has no
  signing identity, which the native macOS build otherwise demands ("Mac Development" cert).
- **Snapshot tests** — the app-hosted iOS screenshot suite, isolated in its own gating job on a concrete
  simulator. Kept apart because its rendering is environment-sensitive (the committed PNGs were recorded
  locally; glass/font rasterization can drift past the perceptual tolerance on a different runtime). It
  **gates** by choice; on failure a small **HTML diff report** is uploaded as an artifact (see the
  snapshot-artifact decision below), and the fix is to inspect the diff and re-record baselines locally
  — never record on CI.

This required **sharing the `Aura` scheme** (`xcshareddata/xcschemes/Aura.xcscheme`, committed): it
previously lived only in gitignored `xcuserdata/`, so a fresh CI checkout couldn't resolve `-scheme Aura`.
