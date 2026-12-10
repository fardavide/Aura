# Recheck the iOS 26 simulator before installing Aura

The hosted compatibility job successfully booted the configured iOS 26 simulator and built Aura.
CoreSimulator then reported code 405 and state `Shutdown` when the install step addressed that
same simulator. The same sequence occurred on [the previous main revision](https://github.com/fardavide/Aura/actions/runs/46315912508/job/141512619380).

Wait for the selected device to be booted immediately before installing. The boot-status command
also starts the device if it is shut down, so installation has a fresh readiness check after the
build. The smoke step still requires a successful install and launch before the runtime tests run.
