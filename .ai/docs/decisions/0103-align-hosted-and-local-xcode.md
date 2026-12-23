# Align hosted and local Xcode builds

With iOS 27.2, the Settings snapshot references were refreshed and all 100 app-hosted cases
passed locally on Xcode 27.3 build 27C47. The hosted Settings shard and unit tests subsequently
passed. The other shard reported different iPad dark-mode glass color mismatches across two
attempts using Xcode 27.0. Locally re-recording three of the affected recording-player
references reproduced their original PNG bytes exactly.

Use the same pinned Xcode 27.3 build 27C47 for every hosted check. Keep iOS 27.2 build 24B8117,
the existing references and comparison thresholds, both shard inventories and the deployment
minimums. The image already includes the exact toolchain. Verify the hosted outcome before
attributing the glass drift to the earlier toolchain difference.
