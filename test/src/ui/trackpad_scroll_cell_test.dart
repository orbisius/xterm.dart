import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// A trackpad's two-finger scroll, reported to a program that asked for the
/// mouse, names the cell under the pointer, so a program that scrolls what is
/// under the pointer (tmux with the mouse on, vim with split windows) scrolls
/// the right pane. The terminal sits at the window's origin, so a global
/// position and a local one are the same point.
void main() {
  testWidgets('a pan after a wheel names the cell under the pointer', (
    tester,
  ) async {
    final mouseHandler = await _pumpMouseProgram(tester);

    await _scrollWheelAt(tester: tester, position: _wheelPoint);

    final wheelCell = _readCellAt(tester: tester, position: _wheelPoint);

    expect(mouseHandler.reportedCells, isNotEmpty);
    expect(mouseHandler.reportedCells.last, wheelCell);

    final reportCountAfterWheel = mouseHandler.reportedCells.length;

    await _panTrackpadAt(tester: tester, position: _panPoint);

    final panCell = _readCellAt(tester: tester, position: _panPoint);

    expect(panCell, isNot(wheelCell));
    expect(
      mouseHandler.reportedCells.length,
      greaterThan(reportCountAfterWheel),
    );
    expect(mouseHandler.reportedCells.last, panCell);
  });

  testWidgets(
    'a pan in a terminal never clicked names the cell under the pointer',
    (tester) async {
      final mouseHandler = await _pumpMouseProgram(tester);

      await _panTrackpadAt(tester: tester, position: _wheelPoint);

      final panCell = _readCellAt(tester: tester, position: _wheelPoint);

      expect(panCell, isNot(const CellOffset(0, 0)));
      expect(mouseHandler.reportedCells, isNotEmpty);
      expect(mouseHandler.reportedCells.last, panCell);
    },
  );
}

const Size _viewSize = Size(400, 300);

/// Far from the top left cell, where a position never recorded resolves.
const Offset _wheelPoint = Offset(300, 240);

/// Near the top left, on a different cell from [_wheelPoint].
const Offset _panPoint = Offset(30, 30);

/// How far the fingers move per step, and in how many steps: several lines in
/// all, as a trackpad delivers a scroll over several frames.
const double _panStepPixels = 30;
const int _panStepCount = 4;

/// A terminal on the alternate screen, with a program that asked for the
/// mouse, filling a box at the window's top left.
Future<_RecordingMouseHandler> _pumpMouseProgram(WidgetTester tester) async {
  final terminal = Terminal(maxLines: 1000);
  final mouseHandler = _RecordingMouseHandler();

  terminal.mouseHandler = mouseHandler;

  final terminalBox = SizedBox(
    width: _viewSize.width,
    height: _viewSize.height,
    child: TerminalView(terminal),
  );

  await tester.pumpWidget(
    MaterialApp(
      home: Align(alignment: Alignment.topLeft, child: terminalBox),
    ),
  );
  await tester.pump();

  terminal.write('\x1b[?1049h\x1b[?1000h');
  await tester.pump();

  return mouseHandler;
}

CellOffset _readCellAt({
  required WidgetTester tester,
  required Offset position,
}) {
  final viewState = tester.state<TerminalViewState>(find.byType(TerminalView));
  final cell = viewState.renderTerminal.getCellOffset(position);

  return cell;
}

Future<void> _scrollWheelAt({
  required WidgetTester tester,
  required Offset position,
}) async {
  final mouse = TestPointer(1, PointerDeviceKind.mouse);

  await tester.sendEventToBinding(mouse.hover(position));
  await tester.pump();
  await tester.sendEventToBinding(mouse.scroll(const Offset(0, 60)));
  await tester.pump();
}

/// Two fingers moving down in steps; each update carries the total moved since
/// the pan began.
Future<void> _panTrackpadAt({
  required WidgetTester tester,
  required Offset position,
}) async {
  final trackpad = await tester.createGesture(
    kind: PointerDeviceKind.trackpad,
  );

  await trackpad.panZoomStart(position);

  for (var step = 1; step <= _panStepCount; step++) {
    final totalPan = Offset(0, _panStepPixels * step);

    await trackpad.panZoomUpdate(position, pan: totalPan);
    await tester.pump();
  }

  await trackpad.panZoomEnd();
  await tester.pump();
}

/// Stands in for a program reading mouse events: records the cell each report
/// names, and answers so the terminal counts the event handled.
class _RecordingMouseHandler implements TerminalMouseHandler {
  final List<CellOffset> reportedCells = <CellOffset>[];

  @override
  String? call(TerminalMouseEvent event) {
    reportedCells.add(event.position);

    return '\x1b[M';
  }
}
