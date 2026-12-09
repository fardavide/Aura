# `.rail`'s blurred backdrop also needed its own rounding — the "always covered" claim was wrong

Reported directly from a rendered screen, right after the centering fix above: on the landscape-phone
`.rail` arrangement, the video's corners were square — a black rectangle visibly overflowing the
rounded border. `slot()`'s own doc comment claimed this couldn't happen ("since both are exactly the
same size here... the opaque sharp layer always fully covers the backdrop"), reasoning only about
*size*, not *shape*: the sharp layer is clipped to a *rounded* rect, so at the 4 corners specifically
it does **not** cover the full square bounds — those corner regions are exactly where an unrounded
backdrop shows through. Same class of bug as the two `growableSlot` corner fixes above, just missed
there because `slot()` was believed unaffected by the "mask/backdrop need their own rounding" fix
(true for the mask, which doesn't apply here since there's no separate growth canvas to mask against
— but false for the backdrop's own shape, which still matters even when it's meant to be fully
hidden). Fixed the same way: `.clipShape(RoundedRectangle(cornerRadius: ... * chrome.borderOpacity))`
on the backdrop, matching the sharp layer.
