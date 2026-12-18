import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

/// Returns true if [logo] is a base64 data-URI (e.g. "data:image/jpeg;base64,...")
bool isBase64Logo(String logo) {
  return logo.startsWith('data:image');
}

/// Decodes the raw bytes from a data-URI string.
Uint8List decodeBase64Logo(String dataUri) {
  final commaIndex = dataUri.indexOf(',');
  if (commaIndex == -1) return Uint8List(0);
  return base64Decode(dataUri.substring(commaIndex + 1));
}

/// Keeps decoded upload logos so ListView rebuilds / channel switches don't
/// re-decode huge base64 strings (that flash was the flicker).
class Base64LogoCache {
  Base64LogoCache._();

  static const _maxEntries = 128;
  static final Map<int, Uint8List> _bytesByKey = {};
  static final List<int> _lru = [];

  static int _keyFor(String dataUri) =>
      Object.hash(dataUri.length, dataUri.hashCode);

  static Uint8List bytesFor(String dataUri) {
    final key = _keyFor(dataUri);
    final cached = _bytesByKey[key];
    if (cached != null) {
      _lru.remove(key);
      _lru.add(key);
      return cached;
    }
    final decoded = decodeBase64Logo(dataUri);
    _bytesByKey[key] = decoded;
    _lru.add(key);
    while (_lru.length > _maxEntries) {
      final evict = _lru.removeAt(0);
      _bytesByKey.remove(evict);
    }
    return decoded;
  }

  static void clear() {
    _bytesByKey.clear();
    _lru.clear();
  }
}

/// A widget that displays a channel logo, supporting both:
///  • Network URLs (via [CachedNetworkImage])
///  • Base64 data URIs (via cached [MemoryImage])
///
/// Falls back to [fallback] when the logo is empty or fails to load.
class ChannelLogo extends StatelessWidget {
  final String logo;
  final double width;
  final double height;
  final BoxFit fit;
  final Widget? fallback;
  final int? memCacheWidth;

  const ChannelLogo({
    super.key,
    required this.logo,
    this.width = 48,
    this.height = 48,
    this.fit = BoxFit.cover,
    this.fallback,
    this.memCacheWidth,
  });

  Widget get _fallbackWidget =>
      fallback ??
      Container(
        width: width,
        height: height,
        color: Colors.white10,
        child: Icon(Icons.tv_rounded, color: Colors.white24, size: width * 0.5),
      );

  @override
  Widget build(BuildContext context) {
    if (logo.isEmpty) return _fallbackWidget;

    // ── Base64 data URI ──────────────────────────────────────────────────
    if (isBase64Logo(logo)) {
      try {
        final bytes = Base64LogoCache.bytesFor(logo);
        if (bytes.isEmpty) return _fallbackWidget;
        // Same MemoryImage instance bytes → ImageCache hit, no flicker.
        return Image(
          image: MemoryImage(bytes),
          width: width,
          height: height,
          fit: fit,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
          errorBuilder: (_, __, ___) => _fallbackWidget,
        );
      } catch (_) {
        return _fallbackWidget;
      }
    }

    // ── Network URL ──────────────────────────────────────────────────────
    return CachedNetworkImage(
      imageUrl: logo,
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: memCacheWidth,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (_, __) => SizedBox(
        width: width,
        height: height,
        child: const Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white24),
          ),
        ),
      ),
      errorWidget: (_, __, ___) => _fallbackWidget,
    );
  }
}
