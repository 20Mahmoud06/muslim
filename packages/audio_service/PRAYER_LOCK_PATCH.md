# Local audio_service 0.18.18 patch

This package is a local copy of audio_service 0.18.18. Its only runtime change
is in Android `AudioServicePlugin.disposeFlutterEngine()`: after the shared
engine's `destroy()` returns normally and the engine cache entry is removed, it
signals the prayer reconciliation coordinator with that exact engine object.
If destruction throws, neither cache removal nor the success signal runs, and
any detached lease remains held fail-closed until process death.

The root dependency override selects this copy because audio_service is a
transitive dependency of `quran_library`. All Dart APIs, audio playback and
service behavior, iOS/macOS/web sources, and transitive package constraints are
otherwise copied unchanged from 0.18.18.
