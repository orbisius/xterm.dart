import 'package:mockito/mockito.dart';
import 'package:test/test.dart';
import 'package:xterm/xterm.dart';

import 'parser_test.mocks.dart';

/// A program's output arrives in pieces, so a sequence can stay unfinished over
/// many writes, and one that is never finished must not make each write slower
/// than the one before.
void main() {
  group('An OSC that arrives in pieces', () {
    test('sets the title wherever it is cut', () {
      for (final end in ['\x07', '\x1b\\']) {
        final output = '\x1b]0;a title$end';

        for (var cut = 1; cut < output.length; cut++) {
          final parser = EscapeParser(MockEscapeHandler());

          parser.write(output.substring(0, cut));
          verifyZeroInteractions(parser.handler);

          parser.write(output.substring(cut));
          verify(parser.handler.setTitle('a title')).called(1);
        }
      }
    });

    test('is never read again, however long it stays open', () {
      final parser = EscapeParser(MockEscapeHandler());
      const start = '\x1b]52;c;';

      parser.write(start);

      for (var write = 1; write <= 10; write++) {
        parser.write('a' * 4096);

        // Going back to the start of the sequence would take this back too.
        expect(parser.tokenEnd, start.length + write * 4096);
      }

      parser.write('\x07');

      final expectedText = 'a' * 40960;
      verify(parser.handler.unknownOSC('52', ['c', expectedText])).called(1);
    });

    test('is dropped whole past 1 MB, and what follows it is kept', () {
      final parser = EscapeParser(MockEscapeHandler());

      parser.write('\x1b]0;');

      for (var write = 0; write < 300; write++) {
        parser.write('a' * 4096);
      }

      parser.write('\x07\x1b]2;next\x07');

      verify(parser.handler.setTitle('next')).called(1);
      verifyNoMoreInteractions(parser.handler);
    });
  });

  group('A CSI that arrives in pieces', () {
    test('works wherever it is cut', () {
      const output = '\x1b[38;5;196m';

      for (var cut = 1; cut < output.length; cut++) {
        final parser = EscapeParser(MockEscapeHandler());

        parser.write(output.substring(0, cut));
        parser.write(output.substring(cut));

        verify(parser.handler.setForegroundColor256(196)).called(1);
      }
    });

    test('is skipped to its end once it is too long to be real', () {
      final parser = EscapeParser(MockEscapeHandler());

      parser.write('\x1b[');

      for (var write = 0; write < 10; write++) {
        parser.write('1;' * 2048);
      }

      final readLength = parser.tokenEnd;
      expect(readLength, 2 + 10 * 4096);

      parser.write('1m\x1b[4m');

      verify(parser.handler.setCursorUnderline()).called(1);
      verifyNoMoreInteractions(parser.handler);
    });
  });
}
