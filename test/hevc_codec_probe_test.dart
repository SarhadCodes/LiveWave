import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/hevc_codec_probe.dart';
import 'package:live_wave/live_decode_path.dart';

void main() {
  test('a TV with only a software HEVC decoder stays on software', () {
    final choice = chooseHevcDecode(
      path: LiveDecodePath.tv,
      probeSucceeded: true,
      decoders: const [
        HevcDecoderCandidate(name: 'c2.android.hevc.decoder', hardware: false),
      ],
    );
    expect(choice.hwdec, 'no');
    expect(choice.useHardware, isFalse);
  });

  test('a TV with a hardware HEVC decoder requests copy-back, not direct mediacodec', () {
    final choice = chooseHevcDecode(
      path: LiveDecodePath.tv,
      probeSucceeded: true,
      decoders: const [
        HevcDecoderCandidate(name: 'c2.android.hevc.decoder', hardware: false),
        HevcDecoderCandidate(name: 'OMX.amlogic.hevc.decoder', hardware: true),
      ],
    );
    expect(choice.hwdec, 'mediacodec-copy');
    expect(choice.component, 'OMX.amlogic.hevc.decoder');
    expect(choice.hwdec, isNot('mediacodec'));
  });

  test('phones keep auto-copy', () {
    final choice = chooseHevcDecode(
      path: LiveDecodePath.phone,
      probeSucceeded: true,
      decoders: const [],
    );
    expect(choice.hwdec, 'auto-copy');
  });

  test('rendered fps subtracts vo drops and keeps a real zero', () {
    expect(
      renderedFpsFromDrops(
        containerFps: 50,
        frameDrops: 200,
        previousDrops: 0,
        elapsedSeconds: 5,
      ),
      '10.0 fps',
    );
    expect(
      renderedFpsFromDrops(
        containerFps: 50,
        frameDrops: 400,
        previousDrops: 100,
        elapsedSeconds: 5,
      ),
      '0 fps',
    );
    expect(
      renderedFpsFromDrops(
        containerFps: 50,
        frameDrops: 10,
        previousDrops: null,
        elapsedSeconds: 5,
      ),
      isNull,
    );
  });

  test('av sync of zero is seconds, not unavailable', () {
    expect(formatAvSyncSeconds('0'), '0.000 s');
    expect(formatAvSyncSeconds('43.918035'), '43.918 s');
    expect(formatAvSyncSeconds('unavailable'), 'N/A');
  });
}
