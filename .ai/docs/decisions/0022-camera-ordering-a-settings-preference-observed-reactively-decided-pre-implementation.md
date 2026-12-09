# Camera ordering: a Settings preference, observed reactively (decided, pre-implementation)
User-defined camera order must apply to every camera list (grid, Timeline, future consumers). It is
a **Settings preference**: `[CameraName]` stored on the one `SettingsRepository` (UserDefaults,
per-device like theme). A per-preference `CameraOrderRepository` was rejected — **repositories are
per entity/aggregate, never per function/preference**. Since `SettingsDomain` now needs `CameraName`,
the cross-feature camera entities move to a pure **`CamerasEntities`** target (zero dependencies,
owned by the Cameras vertical: `CameraName`, `CameraStreamSource`) that other features import —
superseding the Events-era "pure domain→domain dependency, no shared kernel" pattern. Entity modules
are **per-feature** (`<Feature>Entities`), never one global `Entities` kernel — ownership stays with
the feature. This also breaks the dependency cycle the old pattern would create
(`SettingsDomain → CamerasDomain` for the type while `CamerasDomain → SettingsDomain` for observing
the preference). Propagation is **reactive, not
manual**: the repository exposes the order as a stream (current value first, then changes);
`ObserveCameras` in `CamerasDomain` composes `GetCameras` with it and emits the sorted list, so
ViewModels just `for await` — no re-apply-on-appear. Sort merge rules: saved names first in saved
order; unknown (new) cameras appended keeping the alphabetical fallback; stale names ignored by the
sort. Editor saves preserve entries for cameras not currently listed (e.g. server-disabled) after
the visible ones — so a disabled camera keeps its slot at the cost of truly-removed names lingering
harmlessly in UserDefaults. Implementation notes: the editor is a Settings sub-screen (`List` +
`.onMove`, **save-on-move** — every drag persists immediately and live screens re-sort behind the
sheet); its row is hidden until a connection exists. ViewModel `load()` still returns after the
first emission (the `.refreshable` spinner contract) and hands the stream to a VM-owned observation
task cancelled in `isolated deinit`; the Timeline keeps a stream-maintained latest-cameras value so
an order change landing during the timeline fetch isn't lost. The snapshot fixtures pass an empty
saved order, so the committed Timeline baselines are unchanged. Implementation notes: the editor is a Settings sub-screen (`List` +
`.onMove`, **save-on-move** — every drag persists immediately and live screens re-sort behind the
sheet); its row is hidden until a connection exists. ViewModel `load()` still returns after the
first emission (the `.refreshable` spinner contract) and hands the stream to a VM-owned observation
task cancelled in `isolated deinit`; the Timeline keeps a stream-maintained latest-cameras value so
an order change landing during the timeline fetch isn't lost. The snapshot fixtures pass an empty
saved order, so the committed Timeline baselines are unchanged.
