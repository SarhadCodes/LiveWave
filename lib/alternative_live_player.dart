import 'dart:async';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'diagnostics/player_inspector.dart';
import 'hevc_codec_probe.dart';
import 'ios_live_player.dart';
import 'live_decode_path.dart';
import 'live_stream_config.dart';

/// Alternative Live Player (Player 2)
/// Powered by `media_kit` (libmpv + FFmpeg).
///
/// Features:
/// - Full FFmpeg audio decoder support (including MPEG Audio layer 1/2 `mpga`, MP2, AC3, EAC3, FLAC, Opus)
/// - Full HEVC/H.265, H.264, MPEG-2 video decode with hardware acceleration & software fallback
/// - HLS with fragmented MP4 (fMP4) and MPEG-TS support
/// - Seamless aspect ratio adjustment (Auto, 16:9, 4:3, Stretch, Zoom)
class AlternativeLivePlayerController implements LivePlayerHandle {
  Player? _player;
  VideoController? _videoController;

  String? _currentUrl;
  Map<String, String>? _headers;
  int _aspectMode = 0;
  int _openGeneration = 0;
  bool _ready = false;
  bool _failed = false;
  bool _disposed = false;
  Future<void>? _liveTune;
  Future<void>? _engineReady;
  static const _utils = MethodChannel('com.livewave.player/utils');

  LiveDecodePath _decode = LiveDecodePath.phone;
  HevcDecodeChoice _choice = const HevcDecodeChoice(
    hwdec: 'auto-copy',
    useHardware: true,
    reason: 'phone copy-back',
  );
  DateTime? _decoderRequestedAt;
  String _decoderReported = 'N/A';
  Timer? _diagTimer;
  int _diagGeneration = -1;
  String _diagManufacturer = 'unavailable';
  String _diagModel = 'unavailable';
  String _diagHardware = 'unavailable';
  String _diagApi = 'unavailable';

  static const _diagProperties = <String>[
    'hwdec-current',
    'hwdec',
    'vo',
    'gpu-hwdec-interop',
    'estimated-vf-fps',
    'video-params/fps',
    'container-fps',
    'video-codec',
    'audio-codec',
    'video-bitrate',
    'demuxer-cache-duration',
    'decoder-frame-drop-count',
    'frame-drop-count',
    'video-speed-correction',
    'audio-speed-correction',
  ];

  final List<StreamSubscription<dynamic>> _subscriptions = [];

  @override
  void Function(String event, Map<String, dynamic> data)? onEvent;

  @override
  bool get isDisposed => _disposed;

  @override
  bool get shouldShowLoading => !_ready && !_failed;

  @override
  Future<void> ensureInitialized() async {
    if (_disposed) return;
    _initEngineIfNeeded();
    await _engineReady;
  }

  void _initEngineIfNeeded() {
    _engineReady ??= _createEngine();
  }

  /// WSA and real emulators cannot keep a MediaCodec surface alive.
  /// TV boxes need direct MediaCodec. Copy-back there plays in slow motion.
  Future<LiveDecodePath> _detectDecode() async {
    if (!Platform.isAndroid) return LiveDecodePath.phone;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      final path = liveDecodePath(
        brand: info.brand,
        manufacturer: info.manufacturer,
        model: info.model,
        product: info.product,
        device: info.device,
        hardware: info.hardware,
        board: info.board,
        fingerprint: info.fingerprint,
        features: info.systemFeatures,
      );
      _diagManufacturer = info.manufacturer;
      _diagModel = info.model;
      _diagHardware = info.hardware;
      _diagApi = info.version.sdkInt.toString();
      debugPrint(
        '[AltPlayer/MediaKit] Decode ${path.name} model=${info.model} '
        'hardware=${info.hardware}',
      );
      _logDiagClassification(path);
      return path;
    } catch (e) {
      debugPrint('[AltPlayer/MediaKit] Device check failed: $e');
      debugPrint('[WaveHEVC-DIAG] classify-error error=$e');
      return LiveDecodePath.phone;
    }
  }

  String get _hwdec => _choice.hwdec;

  Future<void> _createEngine() async {
    if (_player != null || _disposed) return;
    _decode = await _detectDecode();
    _choice = await _chooseHevcDecode();
    PlayerInspector.instance.log(
      'decoder',
      'HEVC choice hwdec=${_choice.hwdec}. ${_choice.reason}',
    );
    if (_player != null || _disposed) return;

    final player = Player(
      configuration: const PlayerConfiguration(
        // A few seconds of live video, not the 32 MB default that also
        // keeps already-watched data and delays the first frame.
        bufferSize: 12 * 1024 * 1024,
      ),
    );
    _player = player;

    final videoController = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: _choice.useHardware,
        // Keep the normal Android surface. mediacodec_embed plays audio and
        // leaves the Flutter view black on TV boxes.
        hwdec: _hwdec,
      ),
    );
    _videoController = videoController;
    _liveTune = _applyLiveTuning(player, videoController);

    if (_disposed) return;

    _subscriptions.add(
      player.stream.playing.listen((isPlaying) {
        if (_disposed) return;
        if (isPlaying && !_ready) {
          _ready = true;
          _failed = false;
          onEvent?.call('firstFrameRendered', const {});
          onEvent?.call('playing', const {});
        }
      }),
    );

    _subscriptions.add(
      player.stream.buffering.listen((buffering) {
        if (_disposed) return;
        if (buffering) {
          onEvent?.call('bufferingStart', const {});
        } else if (_ready) {
          onEvent?.call('playing', const {});
        }
      }),
    );

    _subscriptions.add(
      player.stream.videoParams.listen((params) {
        if (_disposed) return;
        final w = params.w ?? 0;
        final h = params.h ?? 0;
        if (w > 0 && h > 0) {
          _noteVideoFrameForDiag();
          if (!_ready) {
            _ready = true;
            _failed = false;
            onEvent?.call('firstFrameRendered', const {});
          }
          onEvent?.call('videoSize', {'width': w, 'height': h});
        }
      }),
    );

    _subscriptions.add(
      player.stream.error.listen((error) {
        if (_disposed) return;
        debugPrint('[AltPlayer/MediaKit] Error: $error');
        debugPrint('[WaveHEVC-DIAG] decoder-error error=$error');
        PlayerInspector.instance.noteMpvDecoderError(error.toString());
        // The picture is already up. Reopening a live stream from a decoder
        // log is what makes WSA flash picture, black, picture, black.
        if (_ready) return;
        _failed = true;
        onEvent?.call('exception', {'error': error.toString()});
      }),
    );

    _subscriptions.add(
      player.stream.log.listen((entry) {
        if (_disposed) return;
        final level = entry.level.toLowerCase();
        if (level != 'error' && level != 'warn' && level != 'fatal') return;
        final text = entry.text.toLowerCase();
        if (!text.contains('codec') &&
            !text.contains('hwdec') &&
            !text.contains('mediacodec')) {
          return;
        }
        PlayerInspector.instance.log(
          'decoder',
          '${entry.prefix}/${entry.level}: ${entry.text}',
        );
      }),
    );
  }

  Future<HevcDecodeChoice> _chooseHevcDecode() async {
    if (Platform.isIOS) {
      // 1080p50 HEVC cannot stay realtime in software. Copy-back keeps the
      // picture on the Flutter texture. Impeller is off on iOS so that texture
      // can draw. Android phone copy-back is unchanged.
      return const HevcDecodeChoice(
        hwdec: 'videotoolbox-copy',
        useHardware: true,
        reason: 'iPhone VideoToolbox copy-back',
      );
    }
    final probed = await _readHevcDecoders();
    if (_decode == LiveDecodePath.phone) {
      final hardware = probed.decoders.where((decoder) => decoder.hardware);
      return HevcDecodeChoice(
        hwdec: 'auto-copy',
        useHardware: true,
        reason: 'phone copy-back',
        component: hardware.isEmpty ? null : hardware.first.name,
      );
    }
    return chooseHevcDecode(
      path: _decode,
      decoders: probed.decoders,
      probeSucceeded: probed.succeeded,
    );
  }

  Future<({List<HevcDecoderCandidate> decoders, bool succeeded})> _readHevcDecoders() async {
    try {
      final raw = await _utils.invokeMethod<List<dynamic>>(
        'listVideoDecoders',
        {'mime': 'video/hevc'},
      );
      final decoders = <HevcDecoderCandidate>[];
      for (final item in raw ?? const <dynamic>[]) {
        if (item is! Map) continue;
        final name = item['name']?.toString().trim() ?? '';
        if (name.isEmpty) continue;
        decoders.add(
          HevcDecoderCandidate(
            name: name,
            hardware: item['hardware'] == true,
            profiles: item['profiles']?.toString() ?? '',
          ),
        );
      }
      final summary = decoders.isEmpty
          ? 'none'
          : decoders
              .map((decoder) => '${decoder.name}${decoder.hardware ? ' hardware' : ' software'}')
              .join(', ');
      PlayerInspector.instance.log('decoder', 'HEVC MediaCodecList: $summary');
      return (decoders: decoders, succeeded: true);
    } catch (_) {
      PlayerInspector.instance.log('decoder', 'HEVC MediaCodecList failed');
      return (decoders: const <HevcDecoderCandidate>[], succeeded: false);
    }
  }

  @override
  Future<void> mountTextureAndAttachSurface() async {}

  @override
  Future<void> waitForSurface({Duration timeout = const Duration(seconds: 10)}) async {}

  @override
  Future<void> setLiveChannel(String url, {Map<String, String>? headers}) async {
    if (_disposed) return;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    _currentUrl = trimmed;
    _headers = headers ?? LiveStreamConfig.headersFor(trimmed);
    _ready = false;
    _failed = false;
    await _open();
  }

  @override
  Future<void> retry() async {
    if (_disposed || _currentUrl == null) return;
    _ready = false;
    _failed = false;
    await _open();
  }

  Future<void> _open() async {
    if (_disposed || _currentUrl == null) return;
    _stopHevcDiag();
    final generation = ++_openGeneration;
    final url = _currentUrl!;

    _initEngineIfNeeded();
    try {
      await _engineReady;
    } catch (e) {
      debugPrint('[AltPlayer/MediaKit] Engine start failed: $e');
    }
    final player = _player;
    if (player == null || _disposed) return;

    final tune = _liveTune;
    if (tune != null) {
      try {
        await tune;
      } catch (e) {
        debugPrint('[AltPlayer/MediaKit] Live tune error: $e');
      }
    }
    if (_disposed || generation != _openGeneration) return;

    final requestHeaders = _headers ?? LiveStreamConfig.headersFor(url);
    debugPrint('[AltPlayer/MediaKit] Opening live stream: $url with headers: $requestHeaders');

    try {
      await player.open(
        Media(
          url,
          httpHeaders: requestHeaders,
        ),
        play: true,
      );

      if (_disposed || generation != _openGeneration) return;
    } catch (e) {
      if (_disposed || generation != _openGeneration) return;
      debugPrint('[AltPlayer/MediaKit] Open error: $e');
      _failed = true;
      _ready = false;
      onEvent?.call('exception', {'error': e.toString()});
    }
  }

  /// Smooth live HEVC: hardware decode, a short filled buffer, no disk cache.
  /// Does not drop frames or resample audio, so the picture stays steady.
  Future<void> _applyLiveTuning(Player player, VideoController video) async {
    try {
      await video.platform.future;
    } catch (e) {
      debugPrint('[AltPlayer/MediaKit] Video controller not ready: $e');
    }
    if (_disposed) return;
    final native = player.platform;
    if (native is! NativePlayer) return;

    final software = !_choice.useHardware;
    final tv = _decode == LiveDecodePath.tv;
    _decoderRequestedAt ??= DateTime.now();
    final tuning = <String, String>{
      'hwdec': _hwdec,
      'hwdec-codecs': 'h264,hevc,mpeg2video,mpeg4,vp8,vp9,av1',
      // Direct mediacodec and gpu-hwdec-interop=mediacodec fail to open on
      // Flutter's gpu surface ("Could not open codec", hwdec-current=no).
      'vd-lavc-threads': '4',
      'demuxer-max-bytes': '${12 * 1024 * 1024}',
      'demuxer-max-back-bytes': '${2 * 1024 * 1024}',
      'demuxer-readahead-secs': software ? '8' : '5',
      'cache-on-disk': 'no',
      // Pausing to refill the cache blanks the surface on WSA.
      'cache-pause': software ? 'no' : 'yes',
      'cache-pause-initial': software ? 'no' : 'yes',
      'cache-pause-wait': '1.2',
      // Phones show every frame. A TV box that falls behind must skip late
      // frames, or the picture plays in slow motion.
      'framedrop': tv ? 'vo' : 'no',
      'video-sync': 'audio',
      'interpolation': 'no',
      if (tv) 'scale': 'bilinear',
      if (tv) 'cscale': 'bilinear',
      if (tv) 'dscale': 'bilinear',
      if (tv) 'dither-depth': 'no',
      if (tv) 'deband': 'no',
      if (tv) 'sigmoid-upscaling': 'no',
      if (tv) 'correct-downscaling': 'no',
      if (tv) 'linear-downscaling': 'no',
      // Direct rendering and exact seeks blank the WSA surface when libmpv
      // rebinds it. Phones keep the faster defaults.
      if (software) 'vd-lavc-dr': 'no',
      if (software) 'hr-seek': 'no',
    };

    for (final entry in tuning.entries) {
      if (_disposed) return;
      try {
        await native.setProperty(entry.key, entry.value);
      } catch (e) {
        debugPrint('[AltPlayer/MediaKit] Skip ${entry.key}: $e');
        if (entry.key == 'hwdec' || entry.key == 'gpu-hwdec-interop') {
          debugPrint(
            '[WaveHEVC-DIAG] decoder-init-error property=${entry.key} error=$e',
          );
          PlayerInspector.instance.noteMpvDecoderInitError(entry.key, e.toString());
        }
      }
    }
  }

  @override
  void applyAspectRatio({required int modeIndex}) {
    _aspectMode = modeIndex;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _stopHevcDiag();
    _disposed = true;
    _openGeneration++;

    for (final sub in _subscriptions) {
      try {
        await sub.cancel();
      } catch (_) {}
    }
    _subscriptions.clear();

    final player = _player;
    _player = null;
    _videoController = null;

    try {
      final native = player?.platform;
      if (native is NativePlayer) {
        // Let go of the hardware decoder and audio output before ExoPlayer
        // (Standard) starts, or the next engine stutters or stays silent.
        for (final entry in const {
          'hwdec': 'no',
          'vid': 'no',
          'ao': 'null',
        }.entries) {
          try {
            await native
                .setProperty(entry.key, entry.value)
                .timeout(const Duration(milliseconds: 400));
          } catch (_) {}
        }
      }
      await player?.stop();
      await player?.dispose();
    } catch (e) {
      debugPrint('[AltPlayer/MediaKit] Dispose error: $e');
    }
  }

  @override
  Widget buildView() {
    final controller = _videoController;
    if (controller == null || _disposed) {
      return const ColoredBox(color: Colors.black);
    }

    BoxFit fit;
    switch (_aspectMode) {
      case 3: // Stretch
        fit = BoxFit.fill;
        break;
      case 4: // Zoom
        fit = BoxFit.cover;
        break;
      default:
        fit = BoxFit.contain;
        break;
    }

    Widget videoWidget = Video(
      controller: controller,
      fit: fit,
      controls: NoVideoControls,
      fill: Colors.black,
    );

    switch (_aspectMode) {
      case 1: // 16:9
        return Center(
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: FittedBox(
              fit: BoxFit.fill,
              child: SizedBox(
                width: 1920,
                height: 1080,
                child: Video(
                  controller: controller,
                  fit: BoxFit.fill,
                  controls: NoVideoControls,
                  fill: Colors.black,
                ),
              ),
            ),
          ),
        );
      case 2: // 4:3
        return Center(
          child: AspectRatio(
            aspectRatio: 4 / 3,
            child: FittedBox(
              fit: BoxFit.fill,
              child: SizedBox(
                width: 1440,
                height: 1080,
                child: Video(
                  controller: controller,
                  fit: BoxFit.fill,
                  controls: NoVideoControls,
                  fill: Colors.black,
                ),
              ),
            ),
          ),
        );
      case 3: // Stretch
        return SizedBox.expand(child: videoWidget);
      case 4: // Zoom
        return SizedBox.expand(child: videoWidget);
      default: // Auto / Contain
        return Center(child: videoWidget);
    }
  }

  void _logDiagClassification(LiveDecodePath path) {
    debugPrint(
      '[WaveHEVC-DIAG] classify path=${path.name} '
      'manufacturer=$_diagManufacturer model=$_diagModel '
      'hardware=$_diagHardware api=$_diagApi',
    );
    PlayerInspector.instance.log('decoder', 'Decode path ${path.name}');
  }

  void _noteVideoFrameForDiag() {
    if (_disposed || _diagGeneration == _openGeneration) return;
    final generation = _openGeneration;
    _diagGeneration = generation;
    unawaited(_emitHevcDiag('first-frame', generation));
    _diagTimer?.cancel();
    _diagTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_disposed || generation != _openGeneration) return;
      unawaited(_emitHevcDiag('interval', generation));
    });
  }

  void _stopHevcDiag() {
    _diagTimer?.cancel();
    _diagTimer = null;
    _diagGeneration = -1;
  }

  Future<void> _emitHevcDiag(String reason, int generation) async {
    if (_disposed || generation != _openGeneration) return;
    final native = _player?.platform;
    if (native is! NativePlayer) {
      debugPrint('[WaveHEVC-DIAG] $reason player=unavailable');
      return;
    }
    final values = <String, String>{};
    for (final name in _diagProperties) {
      if (_disposed || generation != _openGeneration) return;
      values[name] = await _readDiagProperty(native, name);
    }
    if (_disposed || generation != _openGeneration) return;
    final hwdec = values['hwdec-current'] ?? 'unavailable';
    debugPrint(
      '[WaveHEVC-DIAG] $reason path=${_decode.name} '
      'manufacturer=$_diagManufacturer model=$_diagModel '
      'hardware=$_diagHardware api=$_diagApi '
      'hardware-accelerated=${_hardwareAccelerated(hwdec)} '
      'hwdec-current=$hwdec '
      'vo=${values['vo']} '
      'gpu-hwdec-interop=${values['gpu-hwdec-interop']} '
      'estimated-vf-fps=${values['estimated-vf-fps']} '
      'video-params/fps=${values['video-params/fps']} '
      'decoder-frame-drop-count=${values['decoder-frame-drop-count']} '
      'frame-drop-count=${values['frame-drop-count']} '
      'video-speed-correction=${values['video-speed-correction']} '
      'audio-speed-correction=${values['audio-speed-correction']}',
    );
    final avsync = await _readDiagProperty(native, 'avsync');
    final output = await _readDiagProperty(native, 'ao');
    if (_disposed || generation != _openGeneration) return;
    final current = values['hwdec-current'];
    if (_decoderReported == 'N/A' &&
        _decoderRequestedAt != null &&
        current != null &&
        current != 'unavailable') {
      final elapsed = DateTime.now().difference(_decoderRequestedAt!).inMilliseconds;
      _decoderReported = '$elapsed ms until hwdec-current';
    }
    PlayerInspector.instance.applyMpv(
      _mpvObservation(values, avsync: avsync, output: output),
    );
  }

  Future<void> refreshDiagnostics() {
    return _emitHevcDiag('inspector', _openGeneration);
  }

  MpvObservation _mpvObservation(
    Map<String, String> values, {
    required String avsync,
    required String output,
  }) {
    final state = _player?.state;
    final video = state?.track.video;
    final audio = state?.track.audio;
    final width = state?.videoParams.w ?? state?.width ?? video?.w;
    final height = state?.videoParams.h ?? state?.height ?? video?.h;
    String playback = 'N/A';
    if (state != null) {
      if (state.buffering) {
        playback = 'buffering';
      } else if (state.playing) {
        playback = 'playing';
      } else {
        playback = 'paused';
      }
    }
    final device = state?.audioDevice;
    var audioOutput = output;
    if (audioOutput == 'unavailable' && device != null && device.name.trim().isNotEmpty) {
      final description = device.description.trim();
      audioOutput = description.isEmpty ? device.name : '${device.name} ($description)';
    }
    return MpvObservation(
      playbackState: playback,
      resolution: width != null && height != null && width > 0 && height > 0
          ? '${width}x$height'
          : 'N/A',
      codec: _prefer(_diagText(video?.codec), values['video-codec']),
      decoderName: _activeDecoder(
        values['hwdec-current'] ?? 'unavailable',
        _diagText(video?.decoder),
      ),
      containerFps: video?.fps == null
          ? _fpsProperty(values['container-fps'])
          : '${video!.fps} fps',
      bitrate: video?.bitrate == null
          ? _bitrateProperty(values['video-bitrate'])
          : '${video!.bitrate} bps',
      speed: state == null ? 'N/A' : state.rate.toString(),
      buffer: _bufferAhead(values['demuxer-cache-duration']),
      hwdecCurrent: values['hwdec-current'] ?? 'unavailable',
      hwdec: values['hwdec'] ?? 'unavailable',
      vo: values['vo'] ?? 'unavailable',
      interop: values['gpu-hwdec-interop'] ?? 'unavailable',
      estimatedFps: values['estimated-vf-fps'] ?? 'unavailable',
      hardwareAccelerated: _hardwareAccelerated(values['hwdec-current'] ?? 'unavailable'),
      decoderFrameDrops: values['decoder-frame-drop-count'] ?? 'unavailable',
      frameDrops: values['frame-drop-count'] ?? 'unavailable',
      audioDecoder: _prefer(
        _diagText(audio?.decoder),
        values['audio-codec'],
      ),
      audioCodec: _prefer(_diagText(audio?.codec), values['audio-codec']),
      audioOutput: audioOutput == 'unavailable' ? 'N/A' : audioOutput,
      audioSpeedCorrection: values['audio-speed-correction'] ?? 'unavailable',
      videoSpeedCorrection: values['video-speed-correction'] ?? 'unavailable',
      avsync: formatAvSyncSeconds(avsync),
      decoderInit: _decoderReported,
      hardwareDecoder: _choice.component ?? 'N/A',
    );
  }

  String _activeDecoder(String hwdecCurrent, String trackDecoder) {
    if (trackDecoder != 'N/A') return trackDecoder;
    switch (hwdecCurrent.trim().toLowerCase()) {
      case '':
      case 'unavailable':
        return 'N/A';
      case 'no':
      case 'none':
      case 'off':
        return 'software';
      default:
        return hwdecCurrent.trim();
    }
  }

  String _bufferAhead(String? cacheSeconds) {
    final text = _diagText(cacheSeconds);
    if (text == 'N/A') return text;
    final seconds = double.tryParse(text);
    if (seconds == null) return text;
    return '${seconds.toStringAsFixed(1)} s ahead';
  }

  String _bitrateProperty(String? raw) {
    final text = _diagText(raw);
    if (text == 'N/A') return text;
    final bits = double.tryParse(text);
    if (bits == null) return text;
    return '${bits.round()} bps';
  }

  String _prefer(String primary, String? fallback) {
    if (primary != 'N/A') return primary;
    return _diagText(fallback);
  }

  String _fpsProperty(String? value) {
    final text = _diagText(value);
    if (text == 'N/A') return text;
    return text.toLowerCase().contains('fps') ? text : '$text fps';
  }

  String _diagText(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty || text == 'null' || text == 'auto' || text == 'no') {
      return 'N/A';
    }
    return text;
  }

  Future<String> _readDiagProperty(NativePlayer native, String name) async {
    try {
      final value = await native
          .getProperty(name, waitForInitialization: false)
          .timeout(const Duration(milliseconds: 400));
      final trimmed = value.trim();
      if (trimmed.isEmpty) return 'unavailable';
      return trimmed;
    } catch (_) {
      return 'unavailable';
    }
  }

  String _hardwareAccelerated(String hwdec) {
    if (hwdec == 'unavailable') return 'unavailable';
    switch (hwdec.toLowerCase()) {
      case 'no':
      case 'none':
      case 'off':
        return 'no';
      default:
        return 'yes';
    }
  }
}
