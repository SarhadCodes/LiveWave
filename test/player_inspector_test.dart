import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/diagnostics/player_inspector.dart';

void main() {
  test('scrub removes stream urls and credentials', () {
    const raw =
        'failed https://cdn.example/live/a.m3u8?token=abc Authorization: Bearer secret';
    final clean = scrubDiagnosticText(raw);
    expect(clean.contains('https://'), isFalse);
    expect(clean.contains('token=abc'), isFalse);
    expect(clean.contains('Bearer'), isFalse);
    expect(clean.contains('[redacted-url]'), isTrue);
    expect(clean.contains('Authorization=[redacted]'), isTrue);
  });

  test('zero measurements stay visible and missing ones stay unavailable', () {
    final inspector = PlayerInspector.instance;
    inspector.beginPlayback(engine: 'Standard (Media3 ExoPlayer)', channel: 'News');
    inspector.applyExoSnapshot({
      'state': 'READY',
      'isPlaying': true,
      'speed': 0,
      'bufferAheadMs': 0,
      'droppedVideoFrames': 0,
      'videoFrameRate': null,
      'videoBitrate': null,
      'audioUnderrun': null,
    });

    expect(inspector.overview['Playback speed'], '0');
    expect(inspector.overview['Buffer state'], '0 ms');
    expect(inspector.performance['Dropped frames'], '0');
    expect(inspector.overview['Container frame rate'], PlayerInspector.unavailable);
    expect(inspector.overview['Bitrate'], PlayerInspector.unavailable);
    expect(inspector.sync['Audio underrun'], PlayerInspector.noneReported);
    expect(
      inspector.unavailableFields().contains('overview.Container frame rate'),
      isTrue,
    );
    expect(
      inspector.unavailableFields().any((item) => item.contains('Audio underrun')),
      isFalse,
    );
    expect(inspector.buildTextReport().contains('token'), isFalse);
  });

  test('buffering duration is counted once and a bare playing event is not', () {
    final inspector = PlayerInspector.instance;
    inspector.beginPlayback(engine: 'HEVC (libmpv)', channel: 'AVA Sport');
    inspector.onLiveEvent('playing', const {});
    expect(
      inspector.events.any((event) => event.message.contains('Buffering ended')),
      isFalse,
    );

    inspector.onLiveEvent('bufferingStart', const {});
    inspector.onLiveEvent('stateChanged', const {'state': 'BUFFERING'});
    inspector.onLiveEvent('playing', const {});

    expect(inspector.lastBufferingDuration.endsWith(' ms'), isTrue);
    expect(inspector.cumulativeBuffering.endsWith(' ms'), isTrue);
    expect(
      inspector.events.where((event) => event.message == 'Buffering started').length,
      1,
    );
    expect(inspector.performance['Cumulative buffering'], inspector.cumulativeBuffering);
  });
}
