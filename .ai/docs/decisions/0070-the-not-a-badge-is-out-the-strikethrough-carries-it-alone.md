# The "NOT A …" badge is out; the strikethrough carries it alone (0.6.12)
0.6.11's marker was a struck-through label **plus** a `Not a <label>` badge, on the argument that a
strikethrough alone could read as "deleted". On a real deployment it shipped a mangled row: the badge
text scales with the label, so `motorcycle` left the row no width and the label, the severity tag
**and** the badge each wrapped mid-word — `Motorc / ycle`, `ALE / RT`, `NOT A MOT / ORCY / CLE`.

- **One signal, not two.** The badge restated in the narrowest place what the event screen's panel
  already says in a full sentence with room to say it ("Reported as not a motorcycle."). The
  strikethrough plus muted ink is the glance-level cue; the sentence is the explanation.
- **The label yields by shrinking, not by truncating or wrapping.** `.lineLimit(1)` +
  `.minimumScaleFactor(0.8)`; truncating to `Motorcyc…` hides *which* object it was, which is the
  only thing the row exists to say. The severity tag takes `.fixedSize()` so it keeps its shape.
- **The fixture was the real defect.** Eight green baselines per state proved nothing because every
  fixture label was `person`, `dog` or `car`. The snapshot fixtures now carry `motorcycle`, so the
  overflow lands in a committed PNG rather than in a user's screenshot. Rule recorded in
  `swift-testing`; the width-planning rule in `swift-style`.
- **The ink is `TextMuted`, not `TextTertiary` (0.6.13).** Tertiary shipped first and read as barely
  dimmed — `#5F5A7C` against a `#1A1630` primary is a shade, not a step, so the strikethrough was
  carrying the whole signal alone. `TextMuted` is the one token that sits furthest back in **both**
  schemes (`#8C87A8` light, `#7C7896` dark); the ramp is otherwise monotonic per scheme, so
  Quaternary/Muted invert between them and only Muted recedes either way. At 17pt bold the label is
  "large text" for contrast purposes, so the dimmer ink still clears the 3:1 threshold.
