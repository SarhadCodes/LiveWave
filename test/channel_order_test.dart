import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/utils/channel_order.dart';

void main() {
  test('reads whole numbers, decimals, and Arabic digits', () {
    expect(parseChannelOrder(4), 4);
    expect(parseChannelOrder(12.0), 12);
    expect(parseChannelOrder('8'), 8);
    expect(parseChannelOrder(' 15 '), 15);
    expect(parseChannelOrder('٣'), 3);
    expect(parseChannelOrder('۴۲'), 42);
    expect(parseChannelOrder('12.'), 12);
    expect(parseChannelOrder(''), null);
    expect(parseChannelOrder('abc'), null);
  });
}
