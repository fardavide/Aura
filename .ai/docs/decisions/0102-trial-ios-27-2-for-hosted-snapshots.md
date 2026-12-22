# Trial iOS 27.2 for hosted snapshot execution

On GitHub's `xcode-27` image `20261216.0451.1`, both snapshot shards compile and boot but
time out before completing the tests. The runner team has acknowledged the matching
[simulator regression](https://github.com/actions/runner-images/issues/15553) and suggested
[iOS 27.2 as a workaround for related hangs](https://github.com/actions/runner-images/issues/15374#issuecomment-7806374344).

Trial the preinstalled iOS 27.2 runtime (24B8117) on the same iPhone 17 with Xcode 27.0
build 27A266a. Limit each shard's execution step to 35 minutes to allow diagnostics to be
collected before the job timeout. Both shard receipts and complete inventory verification
remain required. Compare with the existing references first and record any necessary updates
locally after inspecting actual rendering differences. The runtime change is still unverified
on the hosted runners.
