# Local Workmanager 0.6.0 patch

This package is a local copy of Workmanager 0.6.0. Its only runtime change is in
Android `BackgroundWorker.stopEngine()`: after `FlutterEngine.destroy()` returns
normally, it signals `PrayerReconciliationEngineLeaseCoordinator` with that
same worker-engine object. The local `audio_service` 0.18.18 override emits the
same engine-specific success signal after its shared foreground engine's
`destroy()` returns normally. If either destruction call throws, its signal is
skipped and detached leases remain held fail-closed until process death. The
signals allow cleanup to run off the main thread without treating plugin
detachment as proof that the Dart isolate stopped.

The root `dependency_overrides` entry selects this copy. Work scheduling,
periodicity, retry behavior, Dart APIs, and iOS sources remain the Workmanager
0.6.0 versions.

The foreground engine is supplied by `audio_service`'s shared engine and can be
destroyed by `AudioServicePlugin.disposeFlutterEngine()`. Its local override
emits the success signal only after normal destruction of that exact engine.
An exceptional destruction remains fail-closed until process death.
