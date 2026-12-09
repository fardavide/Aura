# Screenshot CI retains runtime diagnostics (2026-10-01)

The screenshot job can exit unexpectedly while tests are still running and produce no
image mismatches. The HTML diff report alone then contains no evidence of the cause.
Failed runs now also retain the Xcode result bundle so crash reports, timeouts, and test
activities can be inspected. The image report remains the first artifact for visual
mismatches; screenshot cases, reference images, and comparison tolerances are unchanged.
