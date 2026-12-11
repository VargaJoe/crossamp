# CrossAmp documentation

For new releases, see the [MPL source distribution guide](release-licenses.md) and [source build guide](public-source.md). The older beta records below refer to their original terms.

Start with the [project README](../README.md) for product scope and the
[development notes](development.md) for feature details and validation.
This index separates feature behavior, dated proof, future story targets and
release qualification so a historical test result is not read as current
package acceptance.

As of 2026-10-25, the first public beta **0.1.0-rc.2+4** is available at
[crossamp.vargajoe.eu](https://crossamp.vargajoe.eu/), with five MEGA package links
and SHA-256 checksums. The repository stays private; matching source and notices
are distributed alongside the binaries. Windows x64 and Android ARM64 have
accepted bounded local checks, including Windows retained-data installation and
the final no-PVR Motorola API33/4KiB playback/listening and same-key code2→4
update. Actual 16KiB devices, clean Windows machines and broader reliability
remain untested. The release ledger preserves older rc.1 receipts separately.
`main` is the release branch; `develop` holds ongoing work.

## Current state and release preparation

| Document | Use it for |
|---|---|
| [Architecture](architecture.md) | Actual modules, ownership and platform adapters |
| [Implementation roadmap](implementation-tasks.md) | Story status, bounded beta acceptance and remaining work |
| [October 31 feature integration](merge-handoff-2026-10-31.md) | PR25–31 squash commits, reviewed-tree preservation, known defects and the next seek-fix task |
| [CA-MAN-001 seek correction](seek-audio-congestion.md) | Single seek commit per drag, native PCM investigation and Hungarian listening smoke |
| [Release readiness](release-readiness.md) | Public beta scope, signing/build/package instructions and remaining validation |
| [Five-minute beta check](beta-testing.md) | Optional peer smoke test and useful bug-report fields |
| [2026-10-28 owner test guide (HU)](manual-acceptance-2026-10-28-hu.md) | Current A0–M6 feature inventory, updated phone and short/extended manual acceptance steps |
| [Release validation](release-validation.md) | Exact frozen artifact receipts and evidence boundaries |
| [Release licences](release-licenses.md) | Dependency/source inventory and distribution obligations |
| [Source relinking](release-source-relinking.md) | Replaceable library recipes, proof and limits |
| [Privacy](privacy.md) | Local storage, imports and network behavior |
| [Repository cleanup report](repository-cleanup.md) | Current tracked-file/history audit, cleanup and remaining publication limits |

## Feature behavior and bounded evidence

| Area | Documents |
|---|---|
| Classic desktop workflow | [Controls and panel workflow](classic-workflow.md), [source addition modes](source-addition-modes.md), [playlist formats](playlist-formats.md) |
| Remote audio | [Windows HTTP/HTTPS, ICY and HLS sources](remote-media-sources.md), [Android streaming and PCM adapter](android-streaming.md); provider account integration is a separate future story |
| Radio center | [Catalog search, local stations, ICY and reconnect](radio-center.md), shared Windows/Android UI and bounded validation |
| Media library | [Persistent folder/SAF collection, source changes, covers, favorites and saved playlists](media-library.md) |
| Collection tools | [File tags/covers, ratings, listening history, smart lists and relinking](collection-tools.md) |
| System controls | [Queue tools, native platform controls, outputs and sleep timers](system-controls.md) |
| Device link | [Explicit LAN pairing, revocable controls, verified media transfer and playback handoff](device-link.md) |
| Karaoke K1 | [Offline LRC, optional LRCLIB search/download, correction, source clock and Windows/Android stage](karaoke-k1.md), [validation and physical acceptance boundaries](karaoke-k1-validation.md) |
| Feature-window appearance | [Approved full inventory](ui-style-audit-2026-11-01.md), [Windows/Android implementation and manual checks](ui-style-validation-2026-11-01.md) |
| Component behavior and karaoke views | [Owner follow-up: dockable Windows components, one detachable stage, Android modes and More menu](components-and-karaoke-layout-2026-11-01.md) |
| Playback transitions | [Three transition modes](playback-transitions.md), [technical gapless baseline](gapless-playback.md), [historical design and broader targets](radio-mix-playback-plan.md) |
| Visualization | [PCM spectrum](spectrum-analyzer.md), [projectM and imports](community-visualizations.md), [dated user-preset library validation](user-preset-library-validation.md) |
| Android | [Original skin/preset handoff and phone proof](android-phone-proof.md), [Story11 acceptance gates](stories/story11-android-mobile-port.md) |

The dated measurements in these handoffs retain their tested revision, host and
scope. For the current candidate, consult the release ledger. Reports, screenshots,
downloaded preset/skin samples and build products under ignored `build/`, `sample/`
and `vendor/` are local evidence or prepared inputs; a clean clone does not contain
them. Fixture-dependent commands describe their setup and cannot prove an unrun
phone, physical listening or clean-machine trial.

## Story specifications

[Karaoke extension plan](karaoke-plan.md) retains the four milestone design.
Joe authorized K1 Windows/Android implementation on 2026-10-31; see its current
handoff above. K2 practice, K3 microphone/recording and K4 assisted preparation
remain proposals.

The [roadmap](implementation-tasks.md) owns the status inventory. Original
acceptance targets, illustrative APIs and future technical proposals in story
files are not promises that every target or platform is complete.

| Phase | Story specifications |
|---|---|
| Classic foundation | [01 Scaffolding](stories/story01-project-scaffolding.md), [02 WSZ parser](stories/story02-wsz-skin-parser.md), [03 Main layout](stories/story03-main-window-layout.md), [04 Audio playback](stories/story04-basic-audio-playback.md), [05 Local library](stories/story05-local-library-management.md) |
| Audio and streaming | [06 Gapless/EQ](stories/story06-gapless-playback-equalizer.md), [07 Spectrum](stories/story07-spectrum-analyzer.md), [08 Provider integration](stories/story08-streaming-integration.md) |
| AI and mobile | [09 Voice commands](stories/story09-offline-voice-commands.md), [10 Smart Shuffle](stories/story10-ai-smart-shuffle.md), [11 Android proof](stories/story11-android-mobile-port.md) |

## Historical records and session guides

- [Original kickoff](archive/kickoff.md): early aspirations, superseded by the current roadmap and release qualification.
- [September 14 audit](validation-2026-09-14-hu.md): findings at `08868f9`, followed by later repairs.
- [Classic recovery](classic-player-recovery.md): September Windows implementation and test receipts.
- [Visualizer checkpoint pointer](visualizer-checkpoint.md): original interrupted state retained in Git history.
- [Session continuation guide](session-continuation-prompt-hu.md): general workflow with current user instructions and existing PR taking precedence.
- [Repository cleanup session](repository-cleanup-session-hu.md): the bounded cleanup commission and constraints.
