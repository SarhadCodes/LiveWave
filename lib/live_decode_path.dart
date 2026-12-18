/// How the HEVC live player should decode on this Android device.
enum LiveDecodePath {
  /// Windows Subsystem for Android and real emulators. MediaCodec surfaces die.
  software,

  /// Phones. Hardware decode with a copy-back, which stays stable.
  phone,

  /// Android TV and TV boxes. The decoder mode is chosen from MediaCodecList.
  /// Direct mediacodec cannot open on the Flutter gpu surface.
  tv,
}

/// Picks a decode path from Android build fields.
///
/// TV-box ROMs often look like emulators (`generic` fingerprint, product names
/// that contain "sdk"). Those must stay on hardware decode. The build machine
/// name is ignored so a ROM compiled on Windows is not treated as WSA.
LiveDecodePath liveDecodePath({
  required String brand,
  required String manufacturer,
  required String model,
  required String product,
  required String device,
  required String hardware,
  required String board,
  required String fingerprint,
  required List<String> features,
}) {
  final identity = [
    brand,
    manufacturer,
    model,
    product,
    device,
    hardware,
  ].join(' ').toLowerCase();

  if (identity.contains('windows') ||
      identity.contains('microsoft') ||
      identity.contains('subsystem')) {
    return LiveDecodePath.software;
  }

  final hardwareLower = hardware.toLowerCase();
  final modelLower = model.toLowerCase();
  final productLower = product.toLowerCase();
  final brandLower = brand.toLowerCase();
  final manufacturerLower = manufacturer.toLowerCase();
  final realEmulator = hardwareLower.contains('goldfish') ||
      hardwareLower.contains('ranchu') ||
      modelLower.contains('emulator') ||
      modelLower.contains('google_sdk') ||
      modelLower.contains('android sdk') ||
      productLower.contains('sdk_gphone') ||
      productLower.contains('emulator') ||
      productLower.contains('simulator') ||
      productLower.contains('vbox') ||
      brandLower.contains('genymotion') ||
      manufacturerLower.contains('genymotion');
  if (realEmulator) return LiveDecodePath.software;

  final featureText = features.join(' ').toLowerCase();
  if (featureText.contains('android.software.leanback') ||
      featureText.contains('android.hardware.type.television')) {
    return LiveDecodePath.tv;
  }

  final box = [
    hardware,
    board,
    device,
    product,
    model,
    brand,
    manufacturer,
  ].join(' ').toLowerCase();
  const markers = [
    'amlogic',
    'rockchip',
    'allwinner',
    'sunxi',
    'realtek',
    'hi3798',
    's905',
    's912',
    's922',
    's928',
    'h616',
    'h313',
    'h618',
    'rk322',
    'rk332',
    'rk3399',
    'rk356',
    'rk358',
    'cedar',
    'tvbox',
    'mbox',
    'wetek',
    'ugoos',
    'tanix',
    'x96',
    't95',
    'h96',
  ];
  if (markers.any(box.contains)) return LiveDecodePath.tv;

  final fingerprintLower = fingerprint.toLowerCase();
  final genericRom = fingerprintLower.startsWith('generic') ||
      fingerprintLower.startsWith('unknown') ||
      (brandLower.startsWith('generic') && device.toLowerCase().startsWith('generic'));
  if (genericRom) return LiveDecodePath.tv;

  return LiveDecodePath.phone;
}
