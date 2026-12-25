import 'dart:math';

import 'package:test/test.dart';
import 'package:xterm/src/utils/byte_consumer.dart';

List<int> _consumeAll(ByteConsumer consumer) {
  final consumed = <int>[];

  while (consumer.isNotEmpty) {
    consumed.add(consumer.consume());
  }

  return consumed;
}

void main() {
  group('ByteConsumer.add', () {
    const cases = {
      'plain text': 'ls -la',
      'accented and wide characters': 'é漢字',
      'an emoji alone': '\u{1F600}',
      'emoji between letters': 'a\u{1F600}b\u{1F601}',
      'the first and the last character of a pair': '\u{10000}\u{10FFFF}',
      'the characters around the pairs': '\uD7FF\uE000',
      'a first half at the end': 'a\uD83D',
      'a second half at the start': '\uDE00a',
      'a first half before a whole emoji': '\uD83D\u{1F600}',
      'the halves in the wrong order': '\uDE00\uD83D',
    };

    cases.forEach((name, text) {
      test('hands out $name as code points', () {
        final consumer = ByteConsumer()..add(text);

        expect(consumer.length, text.runes.length);
        expect(_consumeAll(consumer), text.runes.toList());
      });
    });

    test('hands out any mix of code units as code points', () {
      // Units around each edge that decides whether two make a pair.
      const units = [0x41, 0xD7FF, 0xD800, 0xDBFF, 0xDC00, 0xDFFF, 0xE000];
      final random = Random(68);

      for (var round = 0; round < 2000; round++) {
        final text = String.fromCharCodes([
          for (var i = 0; i < random.nextInt(12); i++)
            units[random.nextInt(units.length)],
        ]);
        final consumer = ByteConsumer()..add(text);

        expect(
          _consumeAll(consumer),
          text.runes.toList(),
          reason: '${text.codeUnits}',
        );
      }
    });

    test('rolls back across two texts with emoji', () {
      final consumer = ByteConsumer()
        ..add('a\u{1F600}')
        ..add('\u{1F601}b');

      final consumed = _consumeAll(consumer);

      consumer.rollback(3);

      expect(_consumeAll(consumer), consumed.sublist(1));
    });
  });
}
