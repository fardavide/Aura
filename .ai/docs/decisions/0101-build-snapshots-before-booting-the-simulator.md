# Build snapshot tests before booting the simulator

The [December 14 snapshot jobs](https://github.com/fardavide/Aura/actions/runs/49229692584)
both passed. The [December 19 hosted runs](https://github.com/fardavide/Aura/actions/runs/50418157871)
lost the selected simulator after compilation or exceeded the one-hour job limit during
compilation. The runner image changed between the successful and failing runs. The failures did
not produce image comparisons, and the runner logs do not establish why compilation stalled.

Compile the snapshot test bundle for the generic ARM64 iOS Simulator destination before
creating or booting the test-owned device. Prepare the pinned iPhone 17, iOS 27.0 build 24A434,
immediately before enumeration and execution. This removes the dependency on a running
simulator during compilation and shortens the interval between boot readiness and use.

Each shard still builds and executes independently on its own runner. Both receipts must cover
the complete test inventory exactly once, with the existing screenshot baselines and comparison
thresholds. See [the sharding decision](0090-shard-ios-snapshots-across-isolated-runners.md).
