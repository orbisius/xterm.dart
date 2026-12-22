import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// On Linux a letter comes back from the input method after the next key may
/// already have been pressed. These tests play that order by hand: the key
/// events first, the text of the letters later.
void main() {
  /// Mounts a focused terminal on [terminal] with a live input connection.
  Future<void> showTerminal(WidgetTester tester, Terminal terminal) async {
    final view = TerminalView(
      terminal,
      autofocus: true,
    );

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: view)));
    await tester.pump();

    expect(
      tester.testTextInput.hasAnyClients,
      isTrue,
      reason: 'with no input connection no letter would ever come back',
    );
  }

  /// Presses a letter and leaves its text on the way.
  Future<void> pressLetter(WidgetTester tester, LogicalKeyboardKey key) async {
    final wasHandled = await tester.sendKeyEvent(key);

    expect(wasHandled, isFalse, reason: 'the input method must get letters');
  }

  final linux = TargetPlatformVariant.only(TargetPlatform.linux);

  testWidgets('Enter waits for the letters typed before it', (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);
    await pressLetter(tester, LogicalKeyboardKey.keyL);
    await pressLetter(tester, LogicalKeyboardKey.keyS);

    final wasHandled = await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    expect(wasHandled, isTrue);
    expect(sent, isEmpty);

    tester.testTextInput.enterText('l');
    await tester.pump();

    expect(sent, ['l']);

    tester.testTextInput.enterText('s');
    await tester.pump();

    expect(sent, ['l', 's', '\r']);
  }, variant: linux);

  testWidgets('a held key goes out before the letters typed after it',
      (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);
    await pressLetter(tester, LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await pressLetter(tester, LogicalKeyboardKey.keyB);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);

    tester.testTextInput.enterText('a');
    await tester.pump();
    tester.testTextInput.enterText('b');
    await tester.pump();

    expect(sent, ['a', '\r', 'b', '\x7f']);
  }, variant: linux);

  testWidgets('a held Ctrl+C is still Ctrl+C after Ctrl is up', (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);
    await pressLetter(tester, LogicalKeyboardKey.keyA);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    tester.testTextInput.enterText('a');
    await tester.pump();

    expect(sent, ['a', '\x03']);
  }, variant: linux);

  testWidgets('with no letter on its way a key is sent at once',
      (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);
    await pressLetter(tester, LogicalKeyboardKey.keyA);
    tester.testTextInput.enterText('a');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    expect(sent, ['a', '\r']);
  }, variant: linux);

  testWidgets('a letter that never comes back does not hold a key for good',
      (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);
    await pressLetter(tester, LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    expect(sent, isEmpty);

    await tester.pump(const Duration(seconds: 1));

    expect(sent, ['\r']);

    // The lost letter is forgotten, so the next key is not held.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    expect(sent, ['\r', '\r']);
  }, variant: linux);

  testWidgets('Enter waits for an accent and the letter under it',
      (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);

    // The accent key itself carries no character, so only the E is counted.
    await pressLetter(tester, LogicalKeyboardKey.keyE);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    const accent = TextEditingValue(
      text: '´',
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange(start: 0, end: 1),
    );

    tester.testTextInput.updateEditingValue(accent);
    await tester.pump();
    tester.testTextInput.enterText('');
    await tester.pump();

    expect(sent.join(), isEmpty);

    tester.testTextInput.enterText('é');
    await tester.pump();

    expect(sent.join(), 'é\r');
  }, variant: linux);

  testWidgets('a word abandoned while composing holds no later key',
      (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);
    await pressLetter(tester, LogicalKeyboardKey.keyN);

    const composing = TextEditingValue(
      text: 'n',
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange(start: 0, end: 1),
    );

    tester.testTextInput.updateEditingValue(composing);
    await tester.pump();
    tester.testTextInput.enterText('');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    expect(sent.join(), '\r');
  }, variant: linux);

  testWidgets('a key held for one program never reaches the next',
      (tester) async {
    final sentToFirst = <String>[];
    final sentToSecond = <String>[];
    final first = Terminal(onOutput: sentToFirst.add);
    final second = Terminal(onOutput: sentToSecond.add);

    await showTerminal(tester, first);
    await pressLetter(tester, LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await showTerminal(tester, second);

    expect(sentToFirst, ['\r']);

    await tester.pump(const Duration(seconds: 1));

    expect(sentToSecond, isEmpty);
  }, variant: linux);

  testWidgets('a closed terminal leaves no timer behind', (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);
    await pressLetter(tester, LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpWidget(const SizedBox());

    expect(sent, ['\r']);
  }, variant: linux);

  testWidgets('a key is never held where keys arrive one at a time',
      (tester) async {
    final sent = <String>[];
    final terminal = Terminal(onOutput: sent.add);

    await showTerminal(tester, terminal);
    await pressLetter(tester, LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);

    expect(sent, ['\r']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
