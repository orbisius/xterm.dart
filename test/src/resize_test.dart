import 'package:test/test.dart';
import 'package:xterm/xterm.dart';

/// A pane changes size while a program runs in it, at any moment and to any
/// size. What the shell prints afterwards has to land below what it printed
/// before, and no size may stop the terminal.
void main() {
  List<String> readLines(Terminal terminal) {
    final rows = <String>[];

    for (var row = 0; row < terminal.buffer.lines.length; row++) {
      final rowText = terminal.buffer.lines[row].getText();
      rows.add(rowText.trimRight());
    }

    return rows;
  }

  /// A prompt at the bottom of 24 rows, a full-screen program started from it,
  /// the pane resized to [height] rows, and the program ended.
  Terminal endProgramAfterResize({required int height}) {
    final terminal = Terminal(maxLines: 1000);
    terminal.resize(80, 24);

    for (var line = 0; line < 50; line++) {
      terminal.write('output $line\r\n');
    }

    terminal.write('\$ vim\r\n');
    terminal.write('\x1b[?1049h\x1b[2J\x1b[Hin the program');
    terminal.resize(80, height);
    terminal.write('\x1b[?1049l');
    terminal.write('\$ ls');

    return terminal;
  }

  group('A full-screen program that ends after a resize', () {
    for (final height in [24, 23, 10, 1, 30, 60]) {
      test('leaves the prompt under the old output, 24 to $height rows', () {
        final terminal = endProgramAfterResize(height: height);
        final rows = readLines(terminal);

        final programRow = rows.indexOf('\$ vim');

        expect(rows[programRow - 1], 'output 49');
        expect(rows[programRow + 1], '\$ ls');
        expect(terminal.buffer.cursorY, lessThan(height));
      });
    }
  });

  test('a cursor saved on the alternate screen stays on a smaller one', () {
    final terminal = Terminal(maxLines: 1000);
    terminal.resize(80, 24);

    terminal.write('\x1b[?1049h\x1b[24;80H\x1b7');
    terminal.resize(20, 5);
    terminal.write('\x1b8text');

    expect(terminal.buffer.cursorY, lessThan(5));
    expect(readLines(terminal).join(), contains('text'));
  });

  test('a wide character in a pane too narrow for it does not hang', () {
    final terminal = Terminal(maxLines: 1000);
    terminal.resize(80, 24);
    terminal.write('日本語');

    terminal.resize(1, 24);

    expect(terminal.viewWidth, 2);
    expect(readLines(terminal).join(), '日本語');
  });

  test('a wide character left in the last column survives a wider pane', () {
    final terminal = Terminal(maxLines: 1000);
    terminal.resize(80, 24);
    terminal.write('\thello world日本語');

    for (final (width, height) in [
      (8, 28),
      (44, 15),
      (73, 27),
      (8, 39),
      (41, 30),
      (42, 22),
    ]) {
      terminal.resize(width, height);
    }

    expect(terminal.viewWidth, 42);
  });
}
