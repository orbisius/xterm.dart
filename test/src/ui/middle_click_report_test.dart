import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// Turns on mouse tracking with the SGR report, the one format that names the
/// button of a release too.
const _trackMouse = '\x1b[?1000h\x1b[?1006h';

/// The reports of a press and a release of [button] in the top left cell.
List<String> _reportsOf(int button) {
  final reports = ['\x1b[<$button;1;1M', '\x1b[<$button;1;1m'];

  return reports;
}

Future<void> _click({
  required WidgetTester tester,
  required int button,
}) async {
  final viewTopLeft = tester.getTopLeft(find.byType(TerminalView));

  final gesture = await tester.startGesture(
    viewTopLeft + const Offset(2, 2),
    kind: PointerDeviceKind.mouse,
    buttons: button,
  );

  await tester.pump(kPressTimeout);
  await gesture.up();
  await tester.pump(kDoubleTapTimeout);
}

/// A program tells a paste (middle) from a menu (right) only by the button in
/// the report, so each button has to arrive as itself.
void main() {
  late Terminal terminal;
  late List<String> sentReports;
  late List<String> hostCalls;

  setUp(() {
    terminal = Terminal();
    sentReports = <String>[];
    hostCalls = <String>[];

    terminal.onOutput = sentReports.add;
  });

  Future<void> pumpView(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TerminalView(
            terminal,
            controller: TerminalController(
              pointerInputs: const PointerInputs.all(),
            ),
            onSecondaryTapDown: (_, __) => hostCalls.add('down'),
            onSecondaryTapUp: (_, __) => hostCalls.add('up'),
          ),
        ),
      ),
    );
  }

  testWidgets('a middle click is reported as the middle button',
      (tester) async {
    await pumpView(tester);

    terminal.write(_trackMouse);

    await _click(tester: tester, button: kMiddleMouseButton);

    expect(sentReports, _reportsOf(1));
  });

  testWidgets('a right click is still reported as the right button',
      (tester) async {
    await pumpView(tester);

    terminal.write(_trackMouse);

    await _click(tester: tester, button: kSecondaryMouseButton);

    expect(sentReports, _reportsOf(2));
  });

  testWidgets('with no mouse tracking only a right click reaches the host',
      (tester) async {
    await pumpView(tester);

    await _click(tester: tester, button: kMiddleMouseButton);

    expect(hostCalls, isEmpty);

    await _click(tester: tester, button: kSecondaryMouseButton);

    expect(hostCalls, ['down', 'up']);
    expect(sentReports, isEmpty);
  });
}
