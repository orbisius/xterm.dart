import 'package:test/test.dart';
import 'package:xterm/src/core/input/keytab/keytab.dart';
import 'package:xterm/xterm.dart';

void main() {
  group('defaultInputHandler', () {
    test('supports numpad enter', () {
      final output = <String>[];
      final terminal = Terminal(onOutput: output.add);
      terminal.keyInput(TerminalKey.numpadEnter);
      expect(output, ['\r']);
    });
  });

  group('KeytabInputHandler', () {
    test('can insert modifier code', () {
      final handler = KeytabInputHandler(
        Keytab.parse(r'key Home +AnyMod : "\E[1;*H"'),
      );

      final terminal = Terminal(inputHandler: handler);

      late String output;

      terminal.onOutput = (data) {
        output = data;
      };

      terminal.keyInput(TerminalKey.home, ctrl: true);

      expect(output, '\x1b[1;5H');

      terminal.keyInput(TerminalKey.home, shift: true);

      expect(output, '\x1b[1;2H');
    });
  });

  // Meta (Cmd on a Mac, Super elsewhere) holds the app's own shortcuts, so a
  // program must not get Cmd+Option+I as Alt+I.
  group('Meta held', () {
    test('leaves a letter with Meta and Alt to the app', () {
      final output = <String>[];
      final terminal = Terminal(onOutput: output.add);

      final isHandled = terminal.keyInput(
        TerminalKey.keyI,
        alt: true,
        meta: true,
      );

      expect(isHandled, isFalse);
      expect(output, isEmpty);
    });

    test('leaves a letter with Meta and Ctrl to the app', () {
      final output = <String>[];
      final terminal = Terminal(onOutput: output.add);

      final isHandled = terminal.keyInput(
        TerminalKey.keyB,
        ctrl: true,
        meta: true,
      );

      expect(isHandled, isFalse);
      expect(output, isEmpty);
    });

    // Only Meta changes the answer: the same letters without it still go out.
    test('still sends a letter with Ctrl alone and with Alt alone', () {
      final output = <String>[];
      final terminal = Terminal(onOutput: output.add);

      terminal.keyInput(TerminalKey.keyB, ctrl: true);
      terminal.keyInput(TerminalKey.keyI, alt: true);

      expect(output.first, '\x02');
      expect(output.last.codeUnitAt(0), 0x1b);
    });

    // Whether Meta with a key from the key table goes out is a separate
    // decision; today it is sent as the plain key.
    test('still sends a key from the key table with Meta held', () {
      final output = <String>[];
      final terminal = Terminal(onOutput: output.add);

      terminal.keyInput(TerminalKey.arrowUp, meta: true);

      expect(output, ['\x1b[A']);
    });
  });
}
