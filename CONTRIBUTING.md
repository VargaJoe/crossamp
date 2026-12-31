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

## Code, documentation and artwork

Discuss the scope with the maintainer before submitting a patch or creative
work. The project accepts original material only after the rights holder
and VargaJoe have agreed in writing to the terms below. A pull request,
commit, issue comment or checkbox alone does not establish that agreement.

The maintainer must verify the agreement and its scope before merging.
Keep signed copies and identity details outside the repository. Record the
covered revisions privately. If the required rights are unavailable, leave
the contribution out of the project.

## Contributor agreement

Identify the contributor, the project owner operating as VargaJoe, the
specific existing contribution and the rights covered in a separate dated
document signed by both parties. Use a revision identifier or attach the
material. Obtain authorization from an employer or other rights holder
when necessary.

By signing, the contributor confirms that they own or control the rights
they grant and have identified all third-party material and its terms.
The contributor retains ownership and grants the project owner a
worldwide, non-exclusive, royalty-free license for the full duration of
the applicable rights, irrevocable to the extent permitted by law.
The contributor expressly waives payment to the extent legally permitted.

The grant covers use, reproduction, adaptation, translation, modification,
combination with other works, distribution, sale, rental, public display,
performance, communication to the public and making available on demand.
It covers the contribution and its adaptations in source, binary, printed,
digital and hosted forms, for commercial and noncommercial purposes.
The owner may transfer these rights and grant sublicenses through multiple
tiers, including under proprietary, paid or closed-source terms, without
an obligation to publish the source under this agreement.

Agree on attribution in the signed document. Mandatory rights and the
terms of third-party material remain in effect. This grant applies only
to the identified contribution and does not expand public permissions
for the rest of CrossAmp.

## Distribution

See the [CrossAmp Code License 2.0](LICENSE) for distribution terms.
Preserve existing notices and add `SPDX-License-Identifier: LicenseRef-CrossAmp-2.0`
to new application source files. Retain the actual authorship and terms
of third-party code and artwork. See [NOTICE.md](NOTICE.md) for exceptions.
