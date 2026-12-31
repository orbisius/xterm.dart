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
}
