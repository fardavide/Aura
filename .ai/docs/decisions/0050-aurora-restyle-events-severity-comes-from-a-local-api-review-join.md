# Aurora restyle: Events severity comes from a local `/api/review` join (0.6.0)

`/api/events` carries no severity, so an alert is no longer guessed from a label heuristic: a
Events-local read of `/api/review` for the loaded window is joined to the event list by id — an
event is an **alert** when an alert-severity review item lists it in `data.detections`, otherwise a
**detection** (`EventSeverity`, a new required field on `Event`, no default — every call site updates
or the compiler catches it). This is Frigate's own classification, not Aura's approximation, and it
is what the ALERT tag, the gradient thumbnail ring, and the "Latest Alert" hero card actually mean;
the hero reads "Latest Event" on a day with no alert rather than lying about severity it doesn't have.
The subtitle's "Today · N events" count is honestly scoped to the loaded window (no `after=` filter,
`limit: 100`) rather than a second authoritative read — the Cameras tab already owns that number.
