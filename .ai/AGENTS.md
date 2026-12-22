# Aura — agent guide

Aura is a native **iOS + macOS (Multiplatform)** SwiftUI client for **Frigate NVR** — a
personal, single-user, third-party client and portfolio piece.

## Agent harness

`.ai/AGENTS.md` is the canonical instruction file, exposed through the root `AGENTS.md`,
`CLAUDE.md`, and `GEMINI.md` entry points. Reusable workflows and knowledge live in
`.ai/skills/<name>/SKILL.md`; `.claude/skills`, `.agents/skills`, and `.gemini/skills` are native
adapters to that same flat skill tree. Command-like workflows are skills too, with a portable
description plus Claude's `when_to_use` and `user-invocable: true` metadata.

## Read first

- **Before any non-trivial change**, read `.ai/docs/architecture.md` and the decision index at
  `.ai/docs/decisions.md`, then open the decision files relevant to the change.
- **Keep the docs current.** Add each decision as a numbered file in `.ai/docs/decisions/` with
  one entry in the index. Record current state in `status.md` and Frigate findings in
  `frigate-integration.md`. Docs explain the rationale and current state. Skills hold actionable rules.
- **Invoke applicable skills before acting** on a non-trivial task; if none apply, say so.

Project skills (`.ai/skills/<name>/SKILL.md`, invoked through the active tool's skill mechanism):

| Skill | Use it for |
|-------|-----------|
| `architecture` | Layering (feature-vertical Clean Architecture + MVVM), composition root, typed IDs, the cross-platform video/PiP wrapper, storage |
| `swift-style` | Swift 6 / SwiftUI conventions — concurrency, optionality, exhaustive switch, init defaults, styling |
| `swift-testing` | Swift Testing, fakes, decoding tests, the screenshot tests |
| `frigate-rest` | Frigate HTTP API — config, events, recordings/review/VOD timeline, media URLs, JSON, auth |
| `frigate-live` | go2rtc live-stream URL for AVFoundation, src naming, codec/auth caveats |

Global skills also apply (e.g. `tdd`, `typing`, `test-doubles`, `refactor`, `skill-expert`) —
prefer a global skill for language-general rules; add a project skill only for Aura/Swift/Frigate
specifics. `build-test` is the build/test workflow skill. `.claude/` retains Claude-specific
configuration; `.ai/` is the shared agent harness.

## Tech stack (decided — do not substitute)

- Swift 6, strict concurrency = complete, `@MainActor` default isolation.
- SwiftUI + `@Observable`; app deployment target iOS 26 / macOS 26.5 (package minimum macOS 26).
- Video: AVFoundation / AVKit (`AVPlayerViewController` → free PiP on iOS); Liquid Glass (`glassEffect`).
- Networking: `URLSession` + async/await (**no Alamofire**); JSON via `Codable`.
- Storage: `UserDefaults` (config + theme) + Keychain (password). No SwiftData/CloudKit/sync.
- Testing: **Swift Testing** (not XCTest), TDD, plus app-hosted screenshot tests.
- **Shipped code has zero dependencies.** The only dependency is `swift-snapshot-testing`, and it
  is **test-only** (the `AuraTests` app target). Don't add runtime/SPM deps.

## Architecture (see `architecture` + `decisions.md` for detail)

- One local package `AuraKit`: each feature is `Sources/<Feature>/{Domain,Data,Presentation}` as
  separate SwiftPM targets, on shared `Common/*` infra. The app target wires it via a hand-written
  composition root (`AppComposition`).
- **Domain is pure** — no Frigate, no networking; enforced by target dependencies. "Frigate" lives
  only in Data/infra (e.g. `FrigateCamerasRepository`).
- **Constructor injection, no service locator.** Tests build types directly with fakes.
- **Typed throws**: `async throws(<Feature>Error)`. Typed ID wrappers over primitives.

## Conventions that differ from defaults

- **No consecutive uppercase** in our identifiers: `Dto`, `Url`, `Http`, `Id` (Apple's `URL`,
  `HTTPURLResponse`, etc. keep their spelling).
- `execute()`, never `callAsFunction`. Test names read `` `given X when Y then Z` `` (backtick raw
  identifiers).
- No default values in data-class primary inits (defaults belong in factories). No tiny rename-only
  helpers. In `.claude`/`.ai/docs`, describe concepts/contracts, not type/function names.

## Platforms

Multiplatform (`SUPPORTED_PLATFORMS = "iphoneos iphonesimulator macosx"`, device family `1,2`).
iOS-only APIs (`AVPlayerViewController`, `UIBackgroundModes`) stay behind the platform wrapper —
don't scatter `#if os(...)` through feature code, and **don't re-narrow to iOS-only**.

## Engineering principles

- **When in doubt, ask.** Never guess an API/param — especially Frigate endpoints and
  AVFoundation/Keychain. Reading code or the verified `frigate-*` maps is cheap; wrong guesses compound.
- **TDD**: failing test first, minimum to pass, then refactor.
- **Verify before "done"**: builds + tests must pass, and show the evidence.

## Build & test

```bash
cd AuraKit && swift test                                                      # package logic tests (host)
xcodebuild build -scheme Aura -destination 'generic/platform=iOS Simulator' -quiet   # + 'generic/platform=macOS'
xcodebuild test  -scheme Aura -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.2'  # app + screenshot tests
```

- **`main` is PR-gated** (GitHub ruleset: required CI checks, no direct pushes) — land every change
  via a pull request and wait for the checks. **Fetch and rebase onto `origin/main` before
  committing**: the ruleset requires up-to-date branches, and sibling PRs often touch the same
  feature files — sync first so conflicts surface before work piles onto a stale base.
- Package tests via `xcodebuild` (simulator runs) use the shared `AuraKitTests` scheme **from
  inside `AuraKit/`** — the app project's container silently drops package test targets (see
  `build-test` and `decisions.md`).
- Build **one platform at a time with `-jobs` capped** — back-to-back parallel `xcodebuild` once
  exhausted the macOS per-user process limit (`fork: resource temporarily unavailable`).
- **CI** (`.github/workflows/ci.yml`, GitHub-hosted `xcode-27`, pinned Xcode 27.0 build 27A266a)
  runs on push/PR to `main`. Snapshots use iPhone 17 on iOS 27.2 build 24B8117; OS minimums stay unchanged. Snapshot
  baselines are re-recorded **locally**, never on CI. Xcode Cloud is **archive-only** — neither
  test suite can run there (see `decisions.md`).
- Prefer the `ast-index` skill for Swift symbol/usage lookups; fall back to `rg`/`grep`. Reserve Bash
  for git, `xcodebuild`, and non-source work.
</content>
