import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../hevc_codec_probe.dart';

/// Read-only playback diagnostics. Nothing in this type changes a player.
class PlayerInspector extends ChangeNotifier {
  PlayerInspector._();

  static final PlayerInspector instance = PlayerInspector._();

  static const int maxEvents = 200;
  static const String unavailable = 'N/A';
  static const String noneReported = 'none reported';
  static const Duration sampleInterval = Duration(seconds: 5);

  final List<InspectorEvent> events = <InspectorEvent>[];

  String engine = unavailable;
  String channel = unavailable;
  String playbackState = unavailable;
  String timeToFirstFrame = unavailable;
  String cpu = unavailable;
  String memory = unavailable;
  String manufacturer = unavailable;
  String model = unavailable;
  String apiLevel = unavailable;
  String mpvDecoderError = noneReported;

  final Map<String, String> overview = <String, String>{};
  final Map<String, String> decoder = <String, String>{};
  final Map<String, String> performance = <String, String>{};
  final Map<String, String> sync = <String, String>{};

  DateTime? _openedAt;
  bool _deviceReady = false;
  bool _deviceLoading = false;
  double? _dropCount;
  DateTime? _dropAt;
  DateTime? _bufferingSince;
  int _bufferingCumulativeMs = 0;
  String lastBufferingDuration = unavailable;
  String cumulativeBuffering = '0 ms';
  bool _loggedInactiveHardware = false;
  int? _cpuTicks;
  DateTime? _cpuAt;
  String? _lastCodec;
  String? _lastHwdec;
  String? _lastVideoDecoder;

  void beginPlayback({required String engine, required String channel}) {
    this.engine = engine;
    this.channel = scrubDiagnosticText(channel);
    playbackState = unavailable;
    timeToFirstFrame = unavailable;
    mpvDecoderError = noneReported;
    _openedAt = DateTime.now();
    _lastCodec = null;
    _lastHwdec = null;
    _lastVideoDecoder = null;
    _dropCount = null;
    _dropAt = null;
    _bufferingSince = null;
    _bufferingCumulativeMs = 0;
    lastBufferingDuration = unavailable;
    cumulativeBuffering = '0 ms';
    _loggedInactiveHardware = false;
    _seed();
    unawaited(_ensureDevice());
    log(
      'init',
      'Player initialization. Engine: ${this.engine}. Channel: ${this.channel}.',
    );
  }

  void endSession() {
    _cpuTicks = null;
    _cpuAt = null;
  }

  void sampleHost() {
    unawaited(_ensureDevice());
    cpu = _readCpu();
    memory = _readMemory();
    _put(overview, 'Manufacturer', manufacturer);
    _put(overview, 'Model', model);
    _put(overview, 'Android API', apiLevel);
    _put(performance, 'CPU usage', cpu);
    _put(performance, 'Memory usage', memory);
    notifyListeners();
  }

  void onLiveEvent(String event, Map<String, dynamic> data) {
    switch (event) {
      case 'bufferingStart':
        _noteBufferingStart();
      case 'playing':
        _noteBufferingEnd();
      case 'stateChanged':
        final state = data['state']?.toString().trim() ?? '';
        if (state.isEmpty) return;
        if (state == 'BUFFERING') {
          _noteBufferingStart();
          return;
        }
        playbackState = state;
        _put(overview, 'Playback state', state);
        log('state', 'Playback state $state');
      case 'firstFrameRendered':
        if (_openedAt != null && timeToFirstFrame == unavailable) {
          final elapsed = DateTime.now().difference(_openedAt!).inMilliseconds;
          timeToFirstFrame = '$elapsed ms';
          _put(performance, 'Time to first frame', timeToFirstFrame);
        }
        log('frame', 'First frame rendered');
      case 'videoSize':
        final w = data['width'];
        final h = data['height'];
        if (w is num && h is num && w > 0 && h > 0) {
          final size = '${w.round()}x${h.round()}';
          if (overview['Resolution'] != size) {
            _put(overview, 'Resolution', size);
            log('codec', 'Video size $size');
          } else {
            _put(overview, 'Resolution', size);
            notifyListeners();
          }
        }
      case 'exception':
        log('error', 'Playback error ${_one(data['error'])}');
      case 'surfaceAttached':
        log('surface', 'Surface attached');
      case 'surfaceDestroyed':
        log('surface', 'Surface destroyed');
      case 'textureCreated':
        log('surface', 'Surface texture created');
      case 'stallDetected':
        log('frame', 'Frame stall detected');
      case 'readyWithoutFrame':
        log('frame', 'Ready without a video frame');
      default:
        break;
    }
  }

  void _noteBufferingStart() {
    playbackState = 'buffering';
    _put(overview, 'Playback state', playbackState);
    _put(overview, 'Buffer state', 'buffering');
    if (_bufferingSince != null) return;
    _bufferingSince = DateTime.now();
    log('buffer', 'Buffering started');
  }

  void _noteBufferingEnd() {
    playbackState = 'playing';
    _put(overview, 'Playback state', playbackState);
    final started = _bufferingSince;
    if (started == null) return;
    final elapsed = DateTime.now().difference(started).inMilliseconds;
    _bufferingSince = null;
    _bufferingCumulativeMs += elapsed;
    lastBufferingDuration = '$elapsed ms';
    cumulativeBuffering = '$_bufferingCumulativeMs ms';
    _put(performance, 'Last buffering duration', lastBufferingDuration);
    _put(performance, 'Cumulative buffering', cumulativeBuffering);
    log(
      'buffer',
      'Buffering ended after $elapsed ms. Cumulative $_bufferingCumulativeMs ms',
    );
  }

  void noteMpvDecoderError(String message) {
    mpvDecoderError = scrubDiagnosticText(message);
    log('error', 'Decoder error $mpvDecoderError');
  }

  void noteMpvDecoderInitError(String property, String message) {
    log(
      'decoder',
      'Decoder init failed for $property. ${_one(message)}',
    );
  }

  void applyMpv(MpvObservation observation) {
    playbackState = observation.playbackState;
    final hwdec = _raw(observation.hwdecCurrent);
    final codec = _raw(observation.codec);
    if (hwdec != unavailable && hwdec != _lastHwdec) {
      log(
        'decoder',
        _lastHwdec == null
            ? 'Hardware acceleration selection hwdec-current=$hwdec'
            : 'Hardware acceleration changed to $hwdec',
      );
      _lastHwdec = hwdec;
    }
    if (codec != unavailable && codec != _lastCodec) {
      log(
        'codec',
        _lastCodec == null ? 'Video codec $codec' : 'Video codec changed to $codec',
      );
      _lastCodec = codec;
    }
    final decoderName = _raw(observation.decoderName);
    if (decoderName != unavailable && decoderName != _lastVideoDecoder) {
      log('decoder', 'Decoder selected: $decoderName');
      _lastVideoDecoder = decoderName;
    }
    final requested = _raw(observation.hwdec);
    if (!_loggedInactiveHardware &&
        _requestsHardware(requested) &&
        (hwdec == 'no' || hwdec == 'none' || hwdec == 'off')) {
      _loggedInactiveHardware = true;
      log(
        'decoder',
        'Hardware decoder did not activate. Requested $requested, hwdec-current=$hwdec.',
      );
    }
    final rendered = _renderedFps(observation.containerFps, observation.frameDrops);

    overview
      ..['Active player engine'] = engine
      ..['Playback state'] = observation.playbackState
      ..['Current channel'] = channel
      ..['Video codec'] = codec
      ..['Resolution'] = observation.resolution
      ..['Actual rendered FPS'] = rendered
      ..['Container frame rate'] = observation.containerFps
      ..['Bitrate'] = observation.bitrate
      ..['Playback speed'] = observation.speed
      ..['Buffer state'] = observation.buffer
      ..['Manufacturer'] = manufacturer
      ..['Model'] = model
      ..['Android API'] = apiLevel;

    decoder
      ..['hwdec-current'] = hwdec
      ..['hwdec'] = _raw(observation.hwdec)
      ..['vo'] = _raw(observation.vo)
      ..['gpu-hwdec-interop'] = _raw(observation.interop)
      ..['estimated-vf-fps'] = _raw(observation.estimatedFps)
      ..['Decoder name'] = observation.decoderName
      ..['Hardware HEVC decoder'] = observation.hardwareDecoder
      ..['Hardware acceleration'] = _raw(observation.hardwareAccelerated)
      ..['Decoder errors'] = mpvDecoderError
      ..['Decoder frame drops'] = _raw(observation.decoderFrameDrops)
      ..['Frame drops'] = _raw(observation.frameDrops)
      ..['Video decoder (Media3)'] = unavailable
      ..['Audio decoder (Media3)'] = unavailable
      ..['Decoder initialization events'] = unavailable
      ..['Dropped video frames (Media3)'] = unavailable
      ..['Renderer errors'] = noneReported
      ..['Decoder fallback'] = noneReported;

    performance
      ..['Actual rendered FPS'] = rendered
      ..['Estimated rendering FPS'] = _raw(observation.estimatedFps)
      ..['Dropped frames'] = _raw(observation.frameDrops)
      ..['Skipped frames'] = unavailable
      ..['CPU usage'] = cpu
      ..['Memory usage'] = memory
      ..['Playback buffer'] = observation.buffer
      ..['Decoder initialization time'] = observation.decoderInit
      ..['Time to first frame'] = timeToFirstFrame
      ..['Last buffering duration'] = lastBufferingDuration
      ..['Cumulative buffering'] = cumulativeBuffering;

    sync
      ..['Audio decoder'] = observation.audioDecoder
      ..['Audio codec'] = observation.audioCodec
      ..['Audio output'] = observation.audioOutput
      ..['Audio speed correction'] = _raw(observation.audioSpeedCorrection)
      ..['Video speed correction'] = _raw(observation.videoSpeedCorrection)
      ..['A/V synchronization offset'] = _raw(observation.avsync)
      ..['Audio underrun'] = unavailable;

    notifyListeners();
  }

  void onExoEvent(String event, Map<String, dynamic> data) {
    switch (event) {
      case 'videoDecoder':
        final name = _one(data['name']);
        final init = data['initMs'];
        if (_lastVideoDecoder != null &&
            name != unavailable &&
            name != _lastVideoDecoder) {
          log('decoder', 'Video decoder changed from $_lastVideoDecoder to $name');
        } else {
          log('decoder', 'Video decoder selected: $name');
        }
        if (name != unavailable) _lastVideoDecoder = name;
        _put(decoder, 'Video decoder (Media3)', name);
        if (init is num) {
          _put(decoder, 'Decoder initialization events', '${init.toInt()} ms');
          _put(performance, 'Decoder initialization time', '${init.toInt()} ms');
        }
      case 'audioDecoder':
        final name = _one(data['name']);
        log('decoder', 'Audio decoder selected: $name');
        _put(decoder, 'Audio decoder (Media3)', name);
        _put(sync, 'Audio decoder', name);
      case 'droppedFrames':
        final total = data['total'];
        if (total is num) {
          final text = total.toInt().toString();
          decoder['Dropped video frames (Media3)'] = text;
          performance['Dropped frames'] = text;
        }
      case 'audioUnderrun':
        final detail = _one(data['detail']);
        _put(sync, 'Audio underrun', detail);
        log('audio', 'Audio underrun $detail');
      case 'decoderFallback':
        final from = _one(data['from']);
        final to = _one(data['to']);
        final kind = _one(data['kind']);
        final text = '$kind: $from -> $to';
        _put(decoder, 'Decoder fallback', text);
        log('decoder', 'Decoder fallback $text');
      case 'rendererError':
        final kind = _one(data['kind']);
        final error = _one(data['error']);
        _put(decoder, 'Renderer errors', '$kind: $error');
        log('error', 'Renderer error $kind: $error');
      case 'inputFormat':
        final kind = _one(data['kind']);
        final mime = _one(data['mime']);
        final codecs = _one(data['codecs']);
        log('codec', '$kind format $mime codecs $codecs');
        if (kind == 'video' && mime != unavailable) {
          _put(overview, 'Video codec', codecs == unavailable ? mime : '$mime ($codecs)');
        }
      default:
        break;
    }
  }

  void applyExoSnapshot(Map<String, dynamic> raw) {
    final state = raw['state']?.toString();
    final playing = raw['isPlaying'] == true;
    playbackState = _exoState(state, playing);
    final width = raw['videoWidth'];
    final height = raw['videoHeight'];
    final resolution = width is num && height is num && width > 0 && height > 0
        ? '${width.round()}x${height.round()}'
        : unavailable;
    final mime = _blankToNa(raw['videoMime']?.toString());
    final codecs = _blankToNa(raw['videoCodecs']?.toString());
    final codec = mime == unavailable
        ? unavailable
        : (codecs == unavailable ? mime : '$mime ($codecs)');
    if (_lastCodec != null && codec != unavailable && codec != _lastCodec) {
      log('codec', 'Video codec changed to $codec');
    }
    if (codec != unavailable) _lastCodec = codec;

    final videoDecoder = _blankToNa(raw['videoDecoder']?.toString());
    final audioDecoder = _blankToNa(raw['audioDecoder']?.toString());
    if (videoDecoder != unavailable) _lastVideoDecoder = videoDecoder;

    overview
      ..['Active player engine'] = engine
      ..['Playback state'] = playbackState
      ..['Current channel'] = channel
      ..['Video codec'] = codec
      ..['Resolution'] = resolution
      ..['Actual rendered FPS'] = unavailable
      ..['Container frame rate'] = _fps(raw['videoFrameRate'])
      ..['Bitrate'] = _bps(raw['videoBitrate'])
      ..['Playback speed'] = _speed(raw['speed'])
      ..['Buffer state'] = _bufferMs(raw['bufferAheadMs'])
      ..['Manufacturer'] = manufacturer
      ..['Model'] = model
      ..['Android API'] = apiLevel;

    final initMs = raw['videoDecoderInitMs'];
    decoder
      ..['hwdec-current'] = unavailable
      ..['hwdec'] = unavailable
      ..['vo'] = unavailable
      ..['gpu-hwdec-interop'] = unavailable
      ..['estimated-vf-fps'] = unavailable
      ..['Decoder name'] = unavailable
      ..['Hardware acceleration'] = unavailable
      ..['Decoder errors'] = noneReported
      ..['Decoder frame drops'] = unavailable
      ..['Frame drops'] = unavailable
      ..['Video decoder (Media3)'] = videoDecoder
      ..['Audio decoder (Media3)'] = audioDecoder
      ..['Decoder initialization events'] =
          initMs is num ? '${initMs.toInt()} ms' : unavailable
      ..['Dropped video frames (Media3)'] = _count(raw['droppedVideoFrames'])
      ..['Renderer errors'] = _blankToNa(raw['rendererError']?.toString(), emptyAs: noneReported)
      ..['Decoder fallback'] = _blankToNa(raw['decoderFallback']?.toString(), emptyAs: noneReported);

    performance
      ..['Actual rendered FPS'] = unavailable
      ..['Estimated rendering FPS'] = unavailable
      ..['Dropped frames'] = _count(raw['droppedVideoFrames'])
      ..['Skipped frames'] = unavailable
      ..['CPU usage'] = cpu
      ..['Memory usage'] = memory
      ..['Playback buffer'] = _bufferMs(raw['bufferAheadMs'])
      ..['Decoder initialization time'] =
          initMs is num ? '${initMs.toInt()} ms' : unavailable
      ..['Time to first frame'] = timeToFirstFrame
      ..['Last buffering duration'] = lastBufferingDuration
      ..['Cumulative buffering'] = cumulativeBuffering;

    final audioMime = _blankToNa(raw['audioMime']?.toString());
    sync
      ..['Audio decoder'] = audioDecoder
      ..['Audio codec'] = audioMime
      ..['Audio output'] = unavailable
      ..['Audio speed correction'] = unavailable
      ..['Video speed correction'] = unavailable
      ..['A/V synchronization offset'] = unavailable
      ..['Audio underrun'] = _blankToNa(raw['audioUnderrun']?.toString(), emptyAs: noneReported);

    notifyListeners();
  }

  void clearLogs() {
    events.clear();
    notifyListeners();
  }

  String buildTextReport() {
    final buffer = StringBuffer()
      ..writeln('Wave Player Inspector')
      ..writeln('Generated: ${DateTime.now().toUtc().toIso8601String()}')
      ..writeln('Engine: $engine')
      ..writeln('Channel: $channel')
      ..writeln()
      ..writeln('Overview');
    _writeSection(buffer, overview);
    buffer.writeln();
    buffer.writeln('Decoder');
    _writeSection(buffer, decoder);
    buffer.writeln();
    buffer.writeln('Performance');
    _writeSection(buffer, performance);
    buffer.writeln();
    buffer.writeln('Audio / video synchronization');
    _writeSection(buffer, sync);
    buffer.writeln();
    buffer.writeln('Unavailable');
    final missing = unavailableFields();
    if (missing.isEmpty) {
      buffer.writeln('- none');
    } else {
      for (final item in missing) {
        buffer.writeln('- $item');
      }
    }
    buffer.writeln();
    buffer.writeln('Events');
    if (events.isEmpty) {
      buffer.writeln('- none');
    } else {
      for (final event in events.reversed) {
        buffer.writeln(
          '${event.at.toUtc().toIso8601String()} [${event.category}] ${event.message}',
        );
      }
    }
    return buffer.toString();
  }

  Map<String, Object?> buildJsonReport() {
    return <String, Object?>{
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'engine': engine,
      'channel': channel,
      'device': <String, String>{
        'manufacturer': manufacturer,
        'model': model,
        'androidApi': apiLevel,
      },
      'overview': overview,
      'decoder': decoder,
      'performance': performance,
      'sync': sync,
      'unavailable': unavailableFields(),
      'events': events.reversed
          .map(
            (event) => <String, String>{
              'at': event.at.toUtc().toIso8601String(),
              'category': event.category,
              'message': event.message,
            },
          )
          .toList(),
    };
  }

  Future<InspectorReportFiles> writeReportFiles() async {
    final directory = Directory(
      '${(await getTemporaryDirectory()).path}/player_inspector',
    );
    await directory.create(recursive: true);
    final stamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');
    final jsonFile = File('${directory.path}/wave-player-$stamp.json');
    final textFile = File('${directory.path}/wave-player-$stamp.txt');
    final text = buildTextReport();
    await jsonFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(buildJsonReport()),
    );
    await textFile.writeAsString(text);
    return InspectorReportFiles(
      jsonPath: jsonFile.path,
      textPath: textFile.path,
      text: text,
    );
  }

  List<String> unavailableFields() {
    final missing = <String>[];
    void collect(String section, Map<String, String> values) {
      for (final entry in values.entries) {
        if (entry.value == unavailable || entry.value == 'unavailable') {
          missing.add('$section.${entry.key}');
        }
      }
    }

    collect('overview', overview);
    collect('decoder', decoder);
    collect('performance', performance);
    collect('sync', sync);
    return missing;
  }

  void log(String category, String message) {
    events.insert(
      0,
      InspectorEvent(
        at: DateTime.now(),
        category: category,
        message: scrubDiagnosticText(message),
      ),
    );
    if (events.length > maxEvents) {
      events.removeRange(maxEvents, events.length);
    }
    notifyListeners();
  }

  String _renderedFps(String container, String drops) {
    final fps = _leadingNumber(container);
    final count = double.tryParse(drops.trim());
    final now = DateTime.now();
    final previousCount = _dropCount;
    final previousAt = _dropAt;
    if (count != null) {
      _dropCount = count;
      _dropAt = now;
    }
    if (fps == null || count == null || previousCount == null || previousAt == null) {
      return unavailable;
    }
    final elapsed = now.difference(previousAt).inMilliseconds / 1000.0;
    return renderedFpsFromDrops(
          containerFps: fps,
          frameDrops: count,
          previousDrops: previousCount,
          elapsedSeconds: elapsed,
        ) ??
        unavailable;
  }

  bool _requestsHardware(String requested) {
    final value = requested.toLowerCase();
    return value.contains('mediacodec') || value.startsWith('auto');
  }

  void _seed() {
    overview
      ..clear()
      ..['Active player engine'] = engine
      ..['Playback state'] = unavailable
      ..['Current channel'] = channel
      ..['Video codec'] = unavailable
      ..['Resolution'] = unavailable
      ..['Actual rendered FPS'] = unavailable
      ..['Container frame rate'] = unavailable
      ..['Bitrate'] = unavailable
      ..['Playback speed'] = unavailable
      ..['Buffer state'] = unavailable
      ..['Manufacturer'] = manufacturer
      ..['Model'] = model
      ..['Android API'] = apiLevel;
    decoder.clear();
    performance
      ..clear()
      ..['Actual rendered FPS'] = unavailable
      ..['Estimated rendering FPS'] = unavailable
      ..['Dropped frames'] = unavailable
      ..['Skipped frames'] = unavailable
      ..['CPU usage'] = cpu
      ..['Memory usage'] = memory
      ..['Playback buffer'] = unavailable
      ..['Decoder initialization time'] = unavailable
      ..['Time to first frame'] = unavailable
      ..['Last buffering duration'] = lastBufferingDuration
      ..['Cumulative buffering'] = cumulativeBuffering;
    sync
      ..clear()
      ..['Audio decoder'] = unavailable
      ..['Audio codec'] = unavailable
      ..['Audio output'] = unavailable
      ..['Audio speed correction'] = unavailable
      ..['Video speed correction'] = unavailable
      ..['A/V synchronization offset'] = unavailable
      ..['Audio underrun'] = unavailable;
  }

  Future<void> _ensureDevice() async {
    if (_deviceReady || _deviceLoading) return;
    _deviceLoading = true;
    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final info = await plugin.androidInfo;
        manufacturer = _blankToNa(info.manufacturer);
        model = _blankToNa(info.model);
        apiLevel = info.version.sdkInt.toString();
      } else if (Platform.isIOS) {
        final info = await plugin.iosInfo;
        manufacturer = 'Apple';
        model = _blankToNa(info.utsname.machine);
        apiLevel = unavailable;
      }
      _deviceReady = true;
      _put(overview, 'Manufacturer', manufacturer);
      _put(overview, 'Model', model);
      _put(overview, 'Android API', apiLevel);
    } catch (_) {
      _deviceReady = true;
    } finally {
      _deviceLoading = false;
    }
  }

  String _readCpu() {
    if (!Platform.isAndroid && !Platform.isLinux) return unavailable;
    try {
      final stat = File('/proc/self/stat').readAsStringSync();
      final end = stat.lastIndexOf(')');
      if (end < 0 || end + 2 >= stat.length) return unavailable;
      final parts = stat.substring(end + 2).trim().split(RegExp(r'\s+'));
      if (parts.length < 13) return unavailable;
      final ticks = int.parse(parts[11]) + int.parse(parts[12]);
      final now = DateTime.now();
      final previousTicks = _cpuTicks;
      final previousAt = _cpuAt;
      _cpuTicks = ticks;
      _cpuAt = now;
      if (previousTicks == null || previousAt == null) return unavailable;
      final elapsedMs = now.difference(previousAt).inMilliseconds;
      if (elapsedMs <= 0) return unavailable;
      final percent = ((ticks - previousTicks) * 1000 / 100) / elapsedMs * 100;
      if (percent.isNaN || percent.isInfinite || percent < 0) return unavailable;
      return '${percent.toStringAsFixed(1)}%';
    } catch (_) {
      return unavailable;
    }
  }

  String _readMemory() {
    try {
      final rss = ProcessInfo.currentRss;
      if (rss <= 0) return unavailable;
      return '${(rss / (1024 * 1024)).toStringAsFixed(1)} MB';
    } catch (_) {
      return unavailable;
    }
  }

  void _put(Map<String, String> section, String key, String value) {
    section[key] = value;
    notifyListeners();
  }

  void _writeSection(StringBuffer buffer, Map<String, String> values) {
    if (values.isEmpty) {
      buffer.writeln('- none');
      return;
    }
    for (final entry in values.entries) {
      buffer.writeln('${entry.key}: ${entry.value}');
    }
  }
}

class MpvObservation {
  const MpvObservation({
    required this.playbackState,
    required this.resolution,
    required this.codec,
    required this.decoderName,
    required this.containerFps,
    required this.bitrate,
    required this.speed,
    required this.buffer,
    required this.hwdecCurrent,
    required this.hwdec,
    required this.vo,
    required this.interop,
    required this.estimatedFps,
    required this.hardwareAccelerated,
    required this.decoderFrameDrops,
    required this.frameDrops,
    required this.audioDecoder,
    required this.audioCodec,
    required this.audioOutput,
    required this.audioSpeedCorrection,
    required this.videoSpeedCorrection,
    required this.avsync,
    this.decoderInit = PlayerInspector.unavailable,
    this.hardwareDecoder = PlayerInspector.unavailable,
  });

  final String playbackState;
  final String resolution;
  final String codec;
  final String decoderName;
  final String containerFps;
  final String bitrate;
  final String speed;
  final String buffer;
  final String hwdecCurrent;
  final String hwdec;
  final String vo;
  final String interop;
  final String estimatedFps;
  final String hardwareAccelerated;
  final String decoderFrameDrops;
  final String frameDrops;
  final String audioDecoder;
  final String audioCodec;
  final String audioOutput;
  final String audioSpeedCorrection;
  final String videoSpeedCorrection;
  final String avsync;
  final String decoderInit;
  final String hardwareDecoder;
}

class InspectorEvent {
  const InspectorEvent({
    required this.at,
    required this.category,
    required this.message,
  });

  final DateTime at;
  final String category;
  final String message;
}

class InspectorReportFiles {
  const InspectorReportFiles({
    required this.jsonPath,
    required this.textPath,
    required this.text,
  });

  final String jsonPath;
  final String textPath;
  final String text;
}

String scrubDiagnosticText(String input) {
  var text = input;
  text = text.replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '[redacted-url]');
  text = text.replaceAllMapped(
    RegExp(
      r'(authorization|cookie|token|password|passwd|secret)\s*[:=]\s*\S+(?:\s+\S+)?',
      caseSensitive: false,
    ),
    (match) => '${match.group(1)}=[redacted]',
  );
  return text;
}

double? _leadingNumber(String value) {
  final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(value.trim());
  if (match == null) return null;
  return double.tryParse(match.group(0)!);
}

String _raw(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed == 'unavailable' || trimmed == 'null') {
    return PlayerInspector.unavailable;
  }
  return trimmed;
}

String _one(Object? value) {
  if (value == null) return PlayerInspector.unavailable;
  final text = scrubDiagnosticText(value.toString()).trim();
  if (text.isEmpty) return PlayerInspector.unavailable;
  return text;
}

String _blankToNa(String? value, {String emptyAs = PlayerInspector.unavailable}) {
  final trimmed = value?.trim() ?? '';
  if (trimmed.isEmpty || trimmed == 'null' || trimmed == 'unavailable') {
    return emptyAs;
  }
  return trimmed;
}

String _exoState(String? state, bool playing) {
  switch (state) {
    case 'BUFFERING':
      return 'buffering';
    case 'READY':
      return playing ? 'playing' : 'ready';
    case 'IDLE':
      return 'idle';
    case 'ENDED':
      return 'ended';
    default:
      return PlayerInspector.unavailable;
  }
}

String _fps(Object? value) {
  if (value is! num || value <= 0) return PlayerInspector.unavailable;
  return '${value.toStringAsFixed(value is int ? 0 : 2)} fps';
}

String _bps(Object? value) {
  if (value is! num || value <= 0) return PlayerInspector.unavailable;
  return '${(value / 1000).toStringAsFixed(0)} kbps';
}

String _speed(Object? value) {
  if (value is! num) return PlayerInspector.unavailable;
  return value.toString();
}

String _bufferMs(Object? value) {
  if (value is! num || value < 0) return PlayerInspector.unavailable;
  return '${value.round()} ms';
}

String _count(Object? value) {
  if (value is! num || value < 0) return PlayerInspector.unavailable;
  return value.round().toString();
}
