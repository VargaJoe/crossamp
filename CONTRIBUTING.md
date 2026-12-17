# Contributing to CrossAmp

## Bug reports

Use the project's GitHub Issues for reproducible bugs. For a security
concern, follow [SECURITY.md](SECURITY.md) before posting anything publicly.

Include the version or commit, operating system, device or audio output,
steps to reproduce, and the expected and actual behaviour. For a layout
problem include screen size, text scaling and whether the default skin works.
For playback problems mention the format and whether the source is a local
file, a radio station or a network stream.

Remove local paths, private stream URLs, device identifiers, pairing codes
and personal data from logs and screenshots. Share only material you have
permission to distribute. A small synthetic fixture is often enough.

## Code changes

1. Follow the [build guide](docs/public-source.md) to prepare native
   dependencies and generate the offline notices before widget tests.
2. Start a focused branch from the current development branch. If you have
   a source archive, include its `SOURCE_REVISION` in your report or patch.
3. Add a regression test for the behaviour you changed. Keep generated
   output, signing files and local media out of your changes.
4. Describe which platforms you tested. Distinguish a widget test from
   playback on a physical device.

Run the relevant checks from the project root.

```powershell
flutter analyze --no-pub lib test tool
flutter test --no-pub
cargo test --locked --manifest-path native/Cargo.toml --workspace
```

In the development checkout, include new source files and test fixtures
in `tools/public-source-files.txt` when they belong in the release archive.
The exporter reads committed files. Check the resulting ZIP after committing.

## Licensing

Contribute original application changes under the [CrossAmp Code License 1.0](LICENSE).
Preserve existing notices and add `SPDX-License-Identifier: LicenseRef-CrossAmp-1.0`
to new application source files. Retain the actual authorship and terms
of third-party code and artwork. See [NOTICE.md](NOTICE.md) for exceptions.
