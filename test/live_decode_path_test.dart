import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/live_decode_path.dart';

void main() {
  LiveDecodePath path({
    String brand = 'Realme',
    String manufacturer = 'realme',
    String model = 'RMX3851',
    String product = 'RMX3851',
    String device = 'RMX3851',
    String hardware = 'mt6835',
    String board = 'mt6835',
    String fingerprint = 'realme/RMX3851/RMX3851:16/user/release-keys',
    List<String> features = const [],
  }) {
    return liveDecodePath(
      brand: brand,
      manufacturer: manufacturer,
      model: model,
      product: product,
      device: device,
      hardware: hardware,
      board: board,
      fingerprint: fingerprint,
      features: features,
    );
  }

  test('phones keep the stable copy-back path', () {
    expect(path(), LiveDecodePath.phone);
  });

  test('Windows Subsystem for Android stays on software decode', () {
    expect(
      path(
        brand: 'Windows',
        manufacturer: 'Microsoft Corporation',
        model: 'Subsystem for Android(TM)',
        product: 'windows_x86_64',
        device: 'windows',
        hardware: 'windows',
        fingerprint: 'Windows/windows_x86_64/windows:13/user/release-keys',
      ),
      LiveDecodePath.software,
    );
  });

  test('a real emulator stays on software decode', () {
    expect(
      path(hardware: 'ranchu', model: 'sdk_gphone64_arm64', product: 'sdk_gphone64_arm64'),
      LiveDecodePath.software,
    );
  });

  test('a generic TV box is not forced onto software decode', () {
    expect(
      path(
        brand: 'Android',
        manufacturer: 'Amlogic',
        model: 'X96',
        product: 'p281',
        device: 'p281',
        hardware: 'amlogic',
        board: 'p281',
        fingerprint: 'generic/p281/p281:11/user/release-keys',
      ),
      LiveDecodePath.tv,
    );
  });

  test('Android TV with leanback uses direct decode', () {
    expect(
      path(features: const ['android.software.leanback']),
      LiveDecodePath.tv,
    );
  });
}
