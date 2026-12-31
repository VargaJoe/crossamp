import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cross_amp/main.dart' as app;
import 'package:cross_amp/services/device_link_player.dart';
import 'package:cross_amp/services/device_link.dart';
import 'package:cross_amp/services/player_controller.dart';
import 'package:cross_amp/services/player_session.dart';
import 'package:cross_amp/src/rust/api/player.dart' as native;
import 'package:flutter/foundation.dart';
import 'device_link_fixture.dart';
import 'media_library_smoke.dart' show requireLibrarySmokeProfile;

Future<void> main(List<String> arguments) async {
  final child = arguments.isNotEmpty && arguments.first == 'multi_window';
  const support = String.fromEnvironment('CROSSAMP_TEST_SUPPORT');
  const fixtures = String.fromEnvironment('CROSSAMP_LIBRARY_FIXTURE');
  const output = String.fromEnvironment('CROSSAMP_SMOKE_OUTPUT');
  await requireLibrarySmokeProfile(support, fixtures,
      testMode: const bool.fromEnvironment('CROSSAMP_TEST'), child: child);
  await app.main(arguments);
  if (child) return;
  final session = app.activeSession!, player = session.owner!;
  final report = <String, dynamic>{};
  PlayerSession? peerSession;
  Future<void> until(bool Function() done) async {
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    while (!done()) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('Device proof timed out.');
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await player.pollNow();
    }
  }

  void require(bool value, String message) {
    if (!value) throw StateError(message);
  }

  try {
    await until(
        () => session.data.isNotEmpty && session.systemControls != null);
    await player.setVolume(0);
    final bridge = session.ensureDeviceLink();
    final fake = PlayerController(
        backend: DeviceProofBackend(),
        storage: File('$support/proof-peer/queue.json'));
    await fake.initialize();
    peerSession =
        PlayerSession(kind: 'main', rootId: '', window: null, owner: fake);
    final remote = peerSession.ensureDeviceLink();
    require(!bridge.link.isListening,
        'Listener started without explicit user action.');
    await bridge.link.start(InternetAddress.loopbackIPv4);
    await remote.link.start(InternetAddress.loopbackIPv4);
    final connecting = remote.link
        .connect(bridge.link.createInvitation().code, asController: true);
    await until(() => bridge.link.pending.isNotEmpty);
    await bridge.link.approve(bridge.link.pending.single.id);
    final toNative = await connecting;
    report['pairing'] =
        toNative.fingerprint == bridge.link.peers.single.fingerprint;
    final library = await session.ensureMediaLibrary();
    await library.addSource(
        locator: fixtures, name: 'Device fixture', android: false);
    final track = library.tracks.single;
    final item = TrackItem(track.locator, track.title, track.durationMs,
        track.artist, track.album, true, track.id);
    await fake.importTracks([item, item], mode: SourceAddMode.replaceAndPlay);
    await fake.seek(const Duration(seconds: 3));
    Future<void> sendAndAccept(
        DeviceLinkPlayer from, DeviceLinkPlayer to, bool handoff) async {
      final ids = to.offers.map((o) => o.id).toSet();
      final transfer = from.send(from.link.peers.single,
          List.generate(from.player.tracks.length, (i) => i),
          handoff: handoff);
      await until(() => to.offers.any((o) => !ids.contains(o.id)));
      await to.accept(to.offers.firstWhere((o) => !ids.contains(o.id)));
      await transfer;
    }

    await sendAndAccept(remote, bridge, true);
    await until(() =>
        player.playback.status == 'playing' &&
        player.playback.positionMs >= 3000);
    require(
        player.tracks.length == 2 &&
            player.tracks.every((t) => t.libraryId == track.id),
        'Queue/library identity lost.');
    require(player.tracks.map((t) => t.queueId).toSet().length == 2,
        'Duplicate occurrences collapsed.');
    require(
        player.tracks.every((t) => t.source.locator.contains('device-inbox')),
        'Receiver used sender paths.');
    final originalBytes = await File(track.locator).readAsBytes();
    for (final received in player.tracks) {
      require(
          listEquals(
              originalBytes, await File(received.source.locator).readAsBytes()),
          'Transferred bytes differ.');
    }
    var audible = false;
    for (var i = 0; i < 30 && !audible; i++) {
      audible = (await native.visualizerGetBands()).any((b) => b > 0.0001);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    require(audible, 'Native PCM/spectrum did not receive handed-off audio.');
    report['receivedNativePcm'] = true;
    await remote.link.call(toNative.id, 'command', {'op': 'pause'});
    require(player.playback.status == 'paused',
        'Remote Pause bypassed native owner.');
    await remote.link.call(toNative.id, 'command', {'op': 'seek', 'ms': 7000});
    require((player.playback.positionMs - 7000).abs() < 150,
        'Remote finite seek failed.');
    await remote.link.call(toNative.id, 'command', {'op': 'play'});
    await until(() => player.playback.status == 'playing');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await sendAndAccept(bridge, remote, true);
    require(
        player.playback.status == 'paused' && fake.playback.status == 'playing',
        'Native source handoff not confirmed.');
    require(fake.playback.positionMs >= 7000,
        'Native departure used a guessed/zero position.');
    report['nativeDeparturePositionMs'] = fake.playback.positionMs;
    final records = library.history;
    require(records.any((r) => r.outcome == 'deviceDeparture'),
        'Actual departure history missing.');
    report['historyDeparture'] = true;
    await bridge.link.revoke(bridge.link.peers.single.id);
    require(remote.link.peers.isEmpty && bridge.link.peers.isEmpty,
        'Revoke did not clear both peers.');
    report['revoke'] = true;
    final reversed = bridge.link
        .connect(remote.link.createInvitation().code, asController: true);
    await until(() => remote.link.pending.isNotEmpty);
    await remote.link.approve(remote.link.pending.single.id);
    final toFixture = await reversed;
    await bridge.remote.select(toFixture);
    require(session.controlling && session.tracks.length == 2,
        'Main player did not project the remote queue.');
    await session.command('pause');
    require(fake.playback.status == 'paused', 'Main Pause did not reach peer.');
    await session.command('seek', {'ms': 4000});
    await session.command('play');
    require(
        fake.playback.positionMs == 4000 && fake.playback.status == 'playing',
        'Remote seek failed.');
    report['mainController'] = true;
    remote.music.share(remote.link.peers.single, true);
    await bridge.music.listen(toFixture);
    require(
        !session.controlling &&
            fake.playback.status == 'paused' &&
            player.tracks.single.source.isDeviceStream,
        'Stream handoff failed.');
    await until(() =>
        player.playback.status == 'playing' &&
        player.playback.positionMs >= 4100);
    report['streamPositionMs'] = player.playback.positionMs;
    require(player.playback.positionMs < 8000, 'Stream position drifted.');
    await player.seek(const Duration(seconds: 9));
    await until(() => player.playback.positionMs >= 9000);
    report['streamSeek'] = true;
    await player.stop();
    // Device Link lives in its own Flutter engine on desktop.
    await session.command('deviceLink');
    await session.waitUntilPanelReady('deviceLink');
    require(session.panels.containsKey('deviceLink'),
        'Device link window missing.');
    report['uiRoute'] = true;
    await bridge.link.remember(toFixture.id);
    await remote.link.remember(toFixture.id);
    for (final link in [bridge.link, remote.link]) {
      final stored = await link.trustStore!.read();
      require(stored != null && jsonDecode(stored).single['id'] == toFixture.id,
          'Protected pairing record could not be read back.');
      await link.stop();
    }
    await remote.link.start(InternetAddress.loopbackIPv4);
    await bridge.link.start(InternetAddress.loopbackIPv4);
    await bridge.link.reconnect(toFixture.id);
    final fresh = bridge.link.peers.single;
    require(
        fresh.fingerprint != toFixture.fingerprint &&
            fresh.fingerprint == remote.link.peers.single.fingerprint &&
            !remote.music.sharing(remote.link.peers.single),
        'Reconnect did not create an isolated session.');
    await bridge.link.revoke(fresh.id);
    require(
        await bridge.link.trustStore!.read() == null &&
            await remote.link.trustStore!.read() == null,
        'Saved pairing survived revoke.');
    report['protectedReconnect'] = true;
    report['passed'] = true;
  } catch (e, s) {
    report.addAll({'passed': false, 'error': '$e', 'stack': '$s'});
  } finally {
    if (peerSession != null) {
      await peerSession.deviceLink?.close();
      await peerSession.owner!.save();
      peerSession.owner!.dispose();
      peerSession.dispose();
    }
    await File(output).writeAsString(
        const JsonEncoder.withIndent('  ').convert(report),
        flush: true);
    await session.closeAll();
  }
}
