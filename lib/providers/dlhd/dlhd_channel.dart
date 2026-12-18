import 'dlhd_config.dart';

/// DLHD channel metadata. Stream URLs are resolved at play time — never cached permanently.
class DlhdChannel {
  final String id;
  final String name;
  final String logo;
  final String playerUrl;
  final String? category;
  final String? country;
  final String? streamUrl;
  final DateTime? streamExpiresAt;

  const DlhdChannel({
    required this.id,
    required this.name,
    required this.playerUrl,
    this.logo = '',
    this.category,
    this.country,
    this.streamUrl,
    this.streamExpiresAt,
  });

  String get waveId => '$kDlhdIdPrefix$id';

  factory DlhdChannel.fromTestMap(Map<String, String> map) {
    return DlhdChannel(
      id: map['id'] ?? '',
      name: map['name'] ?? 'DLHD',
      playerUrl: map['playerUrl'] ?? '',
      logo: map['logo'] ?? '',
      category: map['category'] ?? kDlhdCategory,
      country: map['country'],
    );
  }

  DlhdChannel copyWith({
    String? streamUrl,
    DateTime? streamExpiresAt,
  }) {
    return DlhdChannel(
      id: id,
      name: name,
      logo: logo,
      playerUrl: playerUrl,
      category: category,
      country: country,
      streamUrl: streamUrl ?? this.streamUrl,
      streamExpiresAt: streamExpiresAt ?? this.streamExpiresAt,
    );
  }
}

/// Result of a fresh play-time resolve. Do not persist [url] across sessions.
class DlhdResolvedStream {
  /// Passed to native OkHttp; stripped before the CDN request.
  static const unwrapHeader = 'X-Wave-Dlhd-Unwrap';

  final String url;
  final Map<String, String> headers;
  final String streamType;
  final DateTime? expiresAt;
  final String refererPage;
  final bool needsSegmentUnwrap;

  const DlhdResolvedStream({
    required this.url,
    required this.headers,
    this.streamType = 'HLS',
    this.expiresAt,
    this.refererPage = '',
    this.needsSegmentUnwrap = false,
  });

  bool get isHls =>
      streamType.toUpperCase() == 'HLS' || url.toLowerCase().contains('.m3u8');

  bool get isExpired {
    final exp = expiresAt;
    if (exp == null) return false;
    return DateTime.now().isAfter(exp);
  }
}
