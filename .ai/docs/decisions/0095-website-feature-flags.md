# 0095. Website-hosted feature flags

Aura reads a public boolean manifest from <https://fardavide.dev/aura/feature-flags.json>. The
website's existing GitHub Pages pipeline publishes it from `public/aura/feature-flags.json` in
the `fardavide/fardavide.github.io` repository. A website change can flip a switch for a feature
already included in an Aura build. The same values apply to everyone.

Declare the feature's identifier and built-in default when adding the feature. At launch and
every time the app becomes active, start a refresh immediately. Continue every five minutes
while any scene is active. Fetching flags never delays launch or depends on a working Frigate
connection. The request uses HTTPS in a dedicated session with a ten-second total timeout.
It carries no Frigate data, credentials, or cookies.

Before a successful fetch, features use their built-in defaults. A valid version-1 manifest
replaces the full set of overrides. Removing a key restores that feature's default. A failed
fetch or an incompatible manifest keeps the last valid values in memory for the current run.
Pages publication and caching determine when the updated manifest reaches devices.
