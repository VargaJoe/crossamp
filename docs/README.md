# CrossAmp documentation

Start with the [project README](../README.md) for setup and product scope.
This index separates feature behavior, dated proof, future story targets and
release qualification so a historical test result is not read as current
package acceptance.

As of 2026-10-13, 0.1.0-rc.1+3 is a local candidate with partial qualification;
publication remains blocked. Frozen native packages use source `43076a9`;
the website follow-up is `2e60066`. Documentation cleanup does not rebuild or
requalify those artifacts. Windows has the documented baseline. Android has
bounded earlier Motorola development and production v1/v2 proof; **v3 device
acceptance is unrun**. Other platform scaffolds do not establish support.

## Current state and release preparation

| Document | Use it for |
|---|---|
| [Architecture](architecture.md) | Actual modules, ownership and platform adapters |
| [Implementation roadmap](implementation-tasks.md) | Story status, remaining gates and accepted order; long playback remains deferred |
| [Release readiness](release-readiness.md) | Candidate scope, signing/build/package instructions and publication blockers |
| [Release validation](release-validation.md) | Exact frozen artifact receipts and evidence boundaries |
| [Release licences](release-licenses.md) | Dependency/source obligations and unresolved distribution gates |
| [Source relinking](release-source-relinking.md) | Replaceable library recipes, proof and limits |
| [Privacy](privacy.md) | Local storage, imports and network behavior |
| [Repository cleanup report](repository-cleanup.md) | Current tracked-file/history audit, cleanup and remaining publication limits |

## Feature behavior and bounded evidence

| Area | Documents |
|---|---|
| Classic desktop workflow | [Controls and panel workflow](classic-workflow.md), [source addition modes](source-addition-modes.md), [playlist formats](playlist-formats.md) |
| Remote audio | [Windows HTTP/HTTPS, ICY and HLS sources](remote-media-sources.md); provider account integration is a separate future story |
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
