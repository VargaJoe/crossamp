# Isolated Android SAF library proof

`../run-android-library-proof.ps1` launches a fresh owned emulator with `-read-only -no-window -no-audio`, refuses an existing serial or occupied port, and installs only `app.crossamp.libraryproof` and its `.test` fixture APK. It stops only the emulator it launched. Existing emulator/physical-device state is never reused.

The target APK compiles the **exact production** `AndroidLibraryAccess.kt`. The constructor accepts an Android `Context` and an activity supplier so the backend needs no Flutter engine. Minimal `MethodCall`/`MethodChannel` transport stand-ins dispatch the production handler; they do not replace any SAF, metadata, filesystem, grant, observer, or copy implementation. Real Dart channel encoding is covered separately by `test/android_library_test.dart`, and the full application build checks actual Flutter linkage.

The instrumentation APK hosts a read-only `DocumentsProvider` and a grant-returning activity under its separate Android UID. The target proof activity redirects the production `ACTION_OPEN_DOCUMENT_TREE` intent to that fixture chooser. Android passes real persistable, read-only tree grants back through the production `result` path. The document authority uses the standard `MANAGE_DOCUMENTS` provider protection and grants access only by tree URI. A separate test-only control provider validates the caller and changes fixture scenarios inside the fixture UID; it never grants document access. Synthetic tone/ID3/artwork assets are generated with Python and ffmpeg into the fresh evidence directory.

Ten main instrumentation tests exercise recursive enumeration with legitimate aliased document IDs, MIME filtering, tag/year/duration/artwork extraction, filename fallback, no eager audio copy, byte-exact on-demand materialization, durable queue retention after removal, preservation of a preexisting grant, provider revocation, failed/loading nested cursors, overlapping roots/canonical IDs/old locators, forged outside-tree rejection, canonical provider-notification invalidation, immutable changed versions, chooser cancellation, and persisted restart setup. The script then force-stops the target and runs an eleventh test in a fresh process proving permission, registered root and queue bytes survive process death.

Evidence contains source and fixture SHA-256 values, device fingerprint, build/install/instrumentation/restart logs, and `result.json`. A production backend source change between compilation and verification invalidates the result. This proof covers the backend on the selected emulator provider; physical SAF providers, the system chooser UI, full Flutter UI, audio decoder/playback, and OS vendor behavior remain separate acceptance.

Run from the repository root:

```powershell
./tests/run-android-library-proof.ps1 -EmulatorPort 5584 -Avd Pixel_4
```

Requires the configured Android SDK/AVD, JDK/Gradle wrapper, Python, and ffmpeg on PATH. `-FixtureEncoder` overrides ffmpeg's location and `-Output` selects a new evidence directory. The runner never modifies a personal media library or publishes anything.
