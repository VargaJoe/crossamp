import 'package:cross_amp/services/player_controller.dart';

/// Test-only peer owner. Production continues to use its single native owner.
class DeviceProofBackend implements AudioBackend {
  Playback state = const Playback();
  final calls = <String>[];
  List<String> paths = [];
  Playback update(
          {String? path, String? status, int? position, double? volume}) =>
      state = Playback(
          path: path ?? state.path,
          title: 'Device fixture',
          status: status ?? state.status,
          positionMs: position ?? state.positionMs,
          durationMs: 20000,
          volume: volume ?? state.volume);
  @override
  Future<Playback> load(String path) async {
    calls.add('load');
    return update(path: path, status: 'stopped', position: 0);
  }

  @override
  Future<Playback> play() async {
    calls.add('play');
    return update(status: 'playing');
  }

  @override
  Future<Playback> pause() async {
    calls.add('pause');
    return update(status: 'paused');
  }

  @override
  Future<Playback> stop() async => update(status: 'stopped', position: 0);
  @override
  Future<Playback> seek(int ms) async {
    calls.add('seek');
    return update(position: ms);
  }

  @override
  Future<Playback> volume(double v) async => update(volume: v);
  @override
  Future<Playback> snapshot() async => state;
  @override
  Future<Playback> queue(List<String> values, bool shuffle, bool repeat) async {
    paths = values;
    return state;
  }

  @override
  Future<Playback> next() async => state;
  @override
  Future<Playback> previous() async => state;
  @override
  Future<Playback> equalizer(
          bool enabled, double preamp, List<double> bands) async =>
      state;
  @override
  Future<Playback> transition(TransitionMode mode, int durationMs) async =>
      state;
  @override
  Future<List<TrackMetadataProbe>> probe(List<String> paths) async => [
        for (final path in paths)
          TrackMetadataProbe(
              path: path, title: 'Device fixture', durationMs: 20000)
      ];
}
