import 'live_decode_path.dart';

class HevcDecoderCandidate {
  const HevcDecoderCandidate({
    required this.name,
    required this.hardware,
    this.profiles = '',
  });

  final String name;
  final bool hardware;
  final String profiles;
}

class HevcDecodeChoice {
  const HevcDecodeChoice({
    required this.hwdec,
    required this.useHardware,
    required this.reason,
    this.component,
  });

  /// libmpv hwdec value that this surface can actually open.
  final String hwdec;

  /// False when the device has no hardware HEVC decoder, or software is required.
  final bool useHardware;

  final String reason;

  /// A hardware HEVC component from MediaCodecList, when one exists.
  final String? component;
}

/// Picks an HEVC mode for the Flutter gpu surface.
///
/// Direct `mediacodec` fails on that surface with "Could not open codec" and
/// libmpv then falls back to software. Copy-back is requested only when
/// MediaCodecList has a hardware HEVC decoder. Activation still has to be
/// confirmed from `hwdec-current`.
HevcDecodeChoice chooseHevcDecode({
  required LiveDecodePath path,
  required List<HevcDecoderCandidate> decoders,
  required bool probeSucceeded,
}) {
  if (path == LiveDecodePath.software) {
    return const HevcDecodeChoice(
      hwdec: 'no',
      useHardware: false,
      reason: 'WSA or emulator software path',
    );
  }
  if (path == LiveDecodePath.phone) {
    return const HevcDecodeChoice(
      hwdec: 'auto-copy',
      useHardware: true,
      reason: 'phone copy-back',
    );
  }
  if (!probeSucceeded) {
    return const HevcDecodeChoice(
      hwdec: 'mediacodec-copy',
      useHardware: true,
      reason:
          'MediaCodec list unavailable. Direct mediacodec cannot open on this surface, so copy-back is requested until hwdec-current confirms it.',
    );
  }
  for (final decoder in decoders) {
    if (!decoder.hardware) continue;
    return HevcDecodeChoice(
      hwdec: 'mediacodec-copy',
      useHardware: true,
      reason:
          'Hardware decoder ${decoder.name} is present. Copy-back is requested because direct mediacodec cannot open on the Flutter gpu surface.',
      component: decoder.name,
    );
  }
  return const HevcDecodeChoice(
    hwdec: 'no',
    useHardware: false,
    reason: 'MediaCodecList has no hardware HEVC decoder',
  );
}

/// Container fps minus vo frame drops per second since the previous sample.
/// Returns null until two samples exist. A result of 0 is a real measurement.
String? renderedFpsFromDrops({
  required double? containerFps,
  required double? frameDrops,
  required double? previousDrops,
  required double elapsedSeconds,
}) {
  if (containerFps == null || containerFps <= 0) return null;
  if (frameDrops == null || previousDrops == null || elapsedSeconds < 1) {
    return null;
  }
  final dropRate = (frameDrops - previousDrops) / elapsedSeconds;
  final rendered = containerFps - dropRate;
  if (rendered.isNaN || rendered.isInfinite) return null;
  if (rendered <= 0) return '0 fps';
  return '${rendered.toStringAsFixed(1)} fps';
}

/// mpv `avsync` is seconds. Zero stays visible as 0.000 s.
String formatAvSyncSeconds(String raw) {
  final value = double.tryParse(raw.trim());
  if (value == null) return 'N/A';
  return '${value.toStringAsFixed(3)} s';
}
