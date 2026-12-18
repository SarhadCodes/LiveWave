import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/services/subtitle_service.dart';

void main() {
  test('parses WebVTT cues that use MM:SS.mmm timestamps', () {
    const vtt = '''
WEBVTT

STYLE
::cue { direction: rtl; }

00:01:02.003 --> 00:01:04.500
Hello hour

01:23.010 --> 01:25.970
Short stamp
''';

    final lines = SubtitleService.parseCueText(vtt);
    expect(lines, hasLength(2));
    expect(lines.first.start, const Duration(hours: 0, minutes: 1, seconds: 2, milliseconds: 3));
    expect(lines.first.text, 'Hello hour');
    expect(lines.last.start, const Duration(minutes: 1, seconds: 23, milliseconds: 10));
    expect(lines.last.end, const Duration(minutes: 1, seconds: 25, milliseconds: 970));
    expect(lines.last.text, 'Short stamp');
  });
}
