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

  group('AltInputHandler', () {
    // Programs bind Alt+P and Alt+Shift+P apart, so a capital is another key.
    test('sends the letter small', () {
      final output = <String>[];
      final terminal = Terminal(onOutput: output.add);

      terminal.keyInput(TerminalKey.keyA, alt: true);
      terminal.keyInput(TerminalKey.keyP, alt: true);
      terminal.keyInput(TerminalKey.keyZ, alt: true);

      expect(output, ['\x1ba', '\x1bp', '\x1bz']);
    });

    // Windows reports AltGr as Ctrl+Alt, and a German layout types @ with it.
    test('leaves a letter with Ctrl and Alt to the text input', () {
      final output = <String>[];
      final terminal = Terminal(onOutput: output.add);

      final isHandled = terminal.keyInput(
        TerminalKey.keyQ,
        ctrl: true,
        alt: true,
      );

      expect(isHandled, isFalse);
      expect(output, isEmpty);
    });

    // Option types characters on a Mac, such as π with P.
    test('leaves a letter with Option to the text input on macOS', () {
      final output = <String>[];

      final terminal = Terminal(
        onOutput: output.add,
        platform: TerminalTargetPlatform.macos,
      );

      final isHandled = terminal.keyInput(TerminalKey.keyP, alt: true);

      expect(isHandled, isFalse);
      expect(output, isEmpty);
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

    // A key that waits for the letters before it is encoded first and sent later.
    test('means nothing to the program when only encoded', () {
      final terminal = Terminal();

      final altOutput = terminal.encodeKey(
        TerminalKey.keyI,
        alt: true,
        meta: true,
      );

      final ctrlOutput = terminal.encodeKey(
        TerminalKey.keyB,
        ctrl: true,
        meta: true,
      );

      expect(altOutput, isNull);
      expect(ctrlOutput, isNull);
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
