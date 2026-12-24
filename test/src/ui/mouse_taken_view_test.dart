import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// A program that takes the mouse while the view is scrolled up into the
/// alternate screen's kept history: the view goes back to the newest line, so
/// a click is reported at the screen row under the pointer, not clamped to the
/// top row from a history row the program no longer shows.
void main() {
  testWidgets('taking the mouse brings the view back to the newest line', (
    tester,
  ) async {
    final terminal = Terminal(maxLines: 1000);
    final mouseHandler = _RecordingMouseHandler();
    final scrollController = ScrollController();

    terminal.mouseHandler = mouseHandler;

    final terminalBox = SizedBox(
      width: _viewSize.width,
      height: _viewSize.height,
      child: TerminalView(terminal, scrollController: scrollController),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Align(alignment: Alignment.topLeft, child: terminalBox),
      ),
    );
    await tester.pump();

    // A full-screen program prints more than a screen, which the alternate
    // screen keeps as history.
    terminal.write('\x1b[?1049h');

    for (var lineIndex = 0; lineIndex < _printedLineCount; lineIndex++) {
      terminal.write('line $lineIndex\r\n');
    }

    await tester.pump();

    final maxScrollExtent = scrollController.position.maxScrollExtent;

    expect(maxScrollExtent, greaterThan(0));

    // The user reads back into that history.
    scrollController.jumpTo(0);
    await tester.pump();

    expect(scrollController.offset, lessThan(maxScrollExtent));

    // The program takes the mouse.
    terminal.write('\x1b[?1000h');
    await tester.pump();

    final viewState = tester.state<TerminalViewState>(
      find.byType(TerminalView),
    );
    final clickedCell = viewState.renderTerminal.getCellOffset(_clickPoint);
    final screenRowUnderPointer = clickedCell.y - terminal.buffer.scrollBack;

    await tester.tapAt(_clickPoint, kind: PointerDeviceKind.mouse);
    await tester.pump(_doubleTapWindow);

    expect(mouseHandler.reportedCells, isNotEmpty);
    expect(screenRowUnderPointer, greaterThan(0));
    expect(mouseHandler.reportedCells.first.y, screenRowUnderPointer);
    expect(scrollController.offset, scrollController.position.maxScrollExtent);
  });
}

const Size _viewSize = Size(400, 300);

/// Well down the screen, so its row cannot be confused with the top one.
const Offset _clickPoint = Offset(30, 200);

const int _printedLineCount = 100;

/// Past the window in which a second click would count as a double click, so
/// the one click is reported on its own.
const Duration _doubleTapWindow = Duration(milliseconds: 400);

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
