# Feature stack integration — 2026-10-31

The owner authorized squash-merging PRs #25–31 into `develop`, keeping one
feature per commit. All seven merges completed. This is a development integration;
the public beta and `main` were not promoted.

| PR | Change | Original reviewed head | Develop squash |
|---|---|---|---|
| [#25](https://github.com/VargaJoe/crossamp/pull/25) | Add Android HTTP, ICY and HLS playback through the shared PCM owner | `f6827fc` | `adf12af` |
| [#26](https://github.com/VargaJoe/crossamp/pull/26) | Add Windows and Android Radio center with bounded reconnect | `3555b88` | `470d6e7` |
| [#27](https://github.com/VargaJoe/crossamp/pull/27) | Add persistent Windows and Android media library | `6baa7c6` | `6494fdb` |
| [#28](https://github.com/VargaJoe/crossamp/pull/28) | Add collection editing, listening history and smart playlists | `db6c1f4` | `dbbef65` |
| [#29](https://github.com/VargaJoe/crossamp/pull/29) | Add queue actions and native system controls on Windows and Android | `12a9807` | `1d3e021` |
| [#30](https://github.com/VargaJoe/crossamp/pull/30) | Add private LAN device linking, media transfer and playback handoff | `c9b27bd` | `02c11af` |
| [#31](https://github.com/VargaJoe/crossamp/pull/31) | Fix Android toolbar panel toggles and settings typography | `3e252cd` | `4c0e661` |

## Content and history verification

Each successor was reparented onto the previous squash using its original Git
tree and a ref update protected by the expected head SHA. The PR was then
retargeted to `develop` and squash-merged with an expected head SHA.

After every merge, the resulting commit had exactly one parent, pointing to the
previous `develop` head, and its full tree matched the original reviewed feature.
The seven-feature range ends at
`4c0e6619776d2846c088f8d091055c772f95a0c9`. Its tree,
`7878170bd55a54f5624076cd33e5d78aa22dd5a5`, is identical to the previously
reviewed/tested `3e252cd` candidate. There is no application-code change caused by
the integration.

Original history and the three pre-existing documentation work files were backed
up before ref changes. Local evidence is under ignored
`build/squash-integration-20261031-201709/`: verified Git bundle, file-hash
manifest, operation ledger and post-merge check logs. These are local recovery
materials, not required clean-clone inputs or public artifacts.

## Review and validation evidence

PR25–30 document independent internal reviews of their final original heads;
PR31 documents internal review and follow-up. GitHub review-submission/thread
lists were empty, and hosted statuses/PR-workflow lists were empty. Do not label
internal review as a GitHub Approved review or local tests as hosted CI.

The unchanged candidate previously passed 637 serial Flutter tests, 38 final
mobile-navigation tests and active-source analysis, alongside the bounded
platform/native checks in each feature document. Fresh post-merge active-source
analysis passed in 9.3 seconds and the full serial Flutter run passed all 637
tests in 2 minutes 23 seconds, with a two-minute per-test timeout. The initial
sandbox-limited Flutter startup stalled before analysis and was stopped; the
targeted SDK-capable rerun supplied these results. Earlier Android/Windows
build receipts retain their original source hashes and hardware limitations.
No new physical-phone acceptance is implied by tree equality.

The documentation follow-up preserves the manual guide and karaoke design and
adds the latest owner-reported defect inventory. It is documentation-only.

## Open defects and next task

[The manual acceptance guide](manual-acceptance-2026-10-28-hu.md) preserves
historical results and the CA-MAN inventory. The next authorized implementation
slice is **CA-MAN-001**, the reported short audible congestion during Android
seeking. Its exact source format, repeatability and root cause are still unknown.

The next task starts from the clean merged `develop` on a separate fix branch.
It should reproduce using disposable local fixtures, inspect source/seek
generation and buffer handling, fix only an established cause, and validate
Windows/Android behavior. Missing physical-phone listening remains explicit.

Device Link's PC-host pairing timeout, playback-dependent transfer observations,
storage/reuse and skipped handoff remain separate follow-ups. Do not silently
turn them into accepted results or expand the seek fix into Device Link redesign.
Karaoke remains [a proposed K1–K4 feature](karaoke-plan.md), following the focused
seek slice.

## Recheck from the repository root

```powershell
git status --short
flutter analyze --no-pub lib test tool
flutter test --no-pub --concurrency=1 --timeout 2m
```

For manual confirmation on the named candidate: local Play/Pause/Stop, repeated
forward/backward seeks, Next, radio Stop, and Android EQ/playlist toggles. The
seek symptom needs actual listening; an advancing clock alone is not a pass.
