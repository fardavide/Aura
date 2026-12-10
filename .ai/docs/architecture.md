# Architecture

Aura is **Clean Architecture, organised feature-vertically** inside a local Swift package
(`AuraKit`), with a thin app target on top. For the actionable rules use the `/architecture`
skill; this is the map and the *why*.

## Layers, per feature

Each feature (`Cameras`, `Events`, `Settings`, `Timeline`) splits into three layers, each its own
SwiftPM target:

- **Domain** — entities, value types, repository *protocols*, use cases, the feature's error.
  Pure: depends on nothing (no networking, no Frigate, no SwiftUI).
- **Data** — DTOs, mappers, and the concrete repository (`Frigate…Repository`) implementing the
  Domain protocol via the shared infra. "Frigate" only ever appears in this layer.
- **Presentation** — SwiftUI views + `@Observable` view models that depend on Domain use cases.

A type referenced by **more than one feature's Domain** moves to the owning feature's pure
`<Feature>Entities` target (e.g. `CamerasEntities`: `CameraName`, `CameraStreamSource`) — zero
dependencies, imported by the other features. Per-feature entity modules, never one global kernel.

Shared infrastructure lives under `Common/*` targets:
- **Common/Network** — generic HTTP transport (`HttpClient`) + auth header.
- **Common/Frigate** — the Frigate adapter: `ServerConfig`, endpoint + media URL builders.
- **Common/Keychain** — secret-storage abstraction.

## The dependency rule (compiler-enforced)

Dependencies point inward; a feature's **Domain depends on nothing**, so it *cannot* import a
DTO, `URLSession`, or anything Frigate — the SwiftPM target simply doesn't list them. The data
source is an implementation detail behind a Domain protocol; the cameras repository is a
`Frigate…Repository`, swappable without touching Domain or Presentation.

## Composition & DI

No service locator. Every type takes its collaborators through its **initializer**. A single
**composition root** in the app target wires the graph from the **resolved** `ActiveServer` — the
one of the connection's two addresses currently in use — so nothing below the root knows a choice
was made. Its optional live scheme and port are selected with the same route; live-source
construction always reuses that API address's host. Frigate's API config and credentials remain
separate; a direct live endpoint never inherits them. The root's screen identity includes the live URL so editing its transport
recreates an existing player without changing the API-bound download identity.
The domain→infra mapping (`ServerConfig(ActiveServer)`) lives in `SettingsData`, because
the reachability probe that makes the choice needs the same mapping. Tests construct types directly
with fakes and never touch the root.

## App shell

The app target hosts only the composition root + a root view that routes between the camera grid
(when a connection is configured) and Settings, and applies the theme. Multiplatform: iOS +
native macOS; iOS-only APIs (PiP, background audio) stay behind a platform wrapper.

The app shell also owns the shared feature flags. It refreshes the public website manifest while
the app is active. Features read observable values with built-in defaults. This client has its own
HTTP session and can start before a Frigate connection is configured.

## Recording media

Recording playback has two media modes behind the same domain use case. Normal speeds use an
authenticated HLS source in a clock-hour window; fast-forward uses authenticated original-file
clips in aligned two-minute windows. Each clip carries its wall-clock range, source offset and
encoded duration. The Data adapter resolves Frigate's mapping; Presentation builds the native
video-only composition. Domain stays independent of AVFoundation. The detail player and grid
share composition construction and preserve their existing wall-clock/gap mapping.

Each playback owner prepares at most one following historical window during the last five
seconds of fast-forward playback. Preparation includes native player readiness and stays in
Presentation. The foreground handoff reuses the prepared player or in-flight request; a failed
speculative request gets a shared foreground retry. Growing windows are fetched on demand so
new recordings cannot be hidden by an early cached result.

## Storage

`UserDefaults` for non-secret connection config — one or two API addresses plus optional per-route live
scheme/port settings, with the remote API under the original single-address keys so older installs keep their
server and historical live proxy — + per-device preferences (theme,
camera order, camera preview mode, camera playback mute, chosen app icon and seasonal icons).
Keychain holds the password. iOS reports which icon is actually displayed.
No SwiftData/CloudKit/sync — Frigate is the source of truth;
cameras/events are fetched fresh. Preferences consumed outside the Settings editor are **observed**
(the repository exposes a stream: current value, then changes), never re-read on appear.
