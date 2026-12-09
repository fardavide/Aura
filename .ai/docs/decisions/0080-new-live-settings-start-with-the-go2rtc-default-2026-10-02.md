# New live settings start with the go2rtc default (2026-10-02)

New server setups prefill HTTP port 1984 for live video, including a local address added
later. Saved custom transports and existing proxy choices keep their settings; clearing
a live port still selects the older Frigate proxy. With no local host, the form discards
the unused local live fields, just as it discards the local API port.

Local and remote ports remain independently editable because a remote proxy or port
mapping can expose the same service on a different port. The user confirmed that setting
the live port to 1984 restored playback in the updated app.
