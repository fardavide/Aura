# Frigate 0.18 live playback shares the selected host with separate transport (2026-10-01)

Frigate 0.18.0 removed the general nginx go2rtc proxy used by Aura's historical live-HLS
URL. The running deployment returns 404 there while API previews continue to work;
direct go2rtc HLS is reachable and plays in native macOS AVPlayer. This supersedes the
earlier assumption that live can always reuse the Frigate API base URL.

- The saved connection retains its required remote and optional local **API** addresses,
  and adds an optional **live scheme and port** for each route. The existing local Frigate probe
  chooses the route; the live URL always uses the host of that selected API address. There is
  no third IP address or independently configured live host.
- Configured live transport uses direct go2rtc HLS with **empty headers**. Frigate credentials
  are never copied to it, even on the same hostname. Separate live authentication needs its
  own explicit design. Preview/event/config/recording connections keep their API address.
- Empty live ports retain the historical proxy for older servers and existing installs.
  Live transport is explicit, no cross-route live fallback occurs, and no server configuration
  is changed. Frigate's API port is never rewritten.
- Editing live transport recreates the screen's player even if the API address is unchanged;
  API-bound download identity remains unchanged. Non-secret live scheme/port settings use separate
  preference keys; the original API keys and Keychain password keep their meaning.
- Live loading and prolonged stalls are bounded; media failure becomes a visible message
  and a Retry action that replaces the stale item. Failure UI stays outside the zoom, and
  the original video host stays mounted so Retry preserves its PiP layer binding.

The native Mac probe decoded all three configured primary streams with advancing player
time. Physical iPhone/iPad playback, remote-network reachability, and PiP remain distinct
verification items; successful HTTP/FFmpeg playback alone does not establish them.
