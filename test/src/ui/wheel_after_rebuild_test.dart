import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/src/ui/scroll_handler.dart';
import 'package:xterm/xterm.dart';

/// PINS that the wheel on the alternate screen sends the program what the wheel
/// moved, whatever happened between two scrolls.
///
/// A host rebuilds the view whenever something it draws changes, and an agent
/// CLI animating a spinner in the window title makes that happen many times a
/// second. A scroll down after such a rebuild sent the program up to six
/// wheel-up reports, so a user scrolling back to reread a question saw the
/// transcript move the wrong way. A font zoom, and mouse reporting turned off
/// and on within one frame, did the same.
void main() {
  testWidgets('a rebuild between two scrolls', _pinScrollAfterRebuild);
  testWidgets('a line height change', _pinScrollAfterZoom);
  testWidgets(
    'mouse reporting off and on in one frame',
    _pinScrollAfterModeFlip,
  );
  testWidgets('movements under a line add up', _pinPartialLinesAddUp);
  testWidgets(
    'movement under a line survives a rebuild',
    _pinPartialLineSurvivesRebuild,
  );
  testWidgets('the cap still drops the excess', _pinCapDropsExcess);
}

const double _viewWidth = 400;
const double _viewHeight = 300;

/// Font sizes whose line heights come out in whole pixels, so a scroll of N
/// lines is exactly N line heights.
const double _startFontSize = 15;
const double _zoomedFontSize = 10;

/// A 20-line spin in one event: well past the per-event cap.
const int _spinLineCount = 20;

/// The view as a host builds it. Pumping it again over a mounted one is the
/// rebuild every test here is about.
Future<void> _pumpView({
  required WidgetTester tester,
  required Terminal terminal,
  double fontSize = _startFontSize,
}) async {
  final textStyle = TerminalStyle(fontSize: fontSize);
  final view = TerminalView(terminal, textStyle: textStyle);
  final app = MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: _viewWidth,
        height: _viewHeight,
        child: view,
      ),
    ),
  );

  await tester.pumpWidget(app);
  await tester.pump();
}

/// A terminal running a full-screen program that asked for the wheel, its
/// view on screen, and the recorder that sees every report.
Future<_WheelFixture> _startProgramThatOwnsWheel(WidgetTester tester) async {
  final terminal = Terminal(maxLines: 1000);
  final mouseHandler = _RecordingMouseHandler();

  terminal.mouseHandler = mouseHandler;

  await _pumpView(tester: tester, terminal: terminal);

  terminal.write('\x1b[?1049h\x1b[?1000h');
  await tester.pump();

  final fixture = _WheelFixture(
    terminal: terminal,
    mouseHandler: mouseHandler,
  );

  return fixture;
}

/// The pixel height of one line, from the render object that owns the grid.
double _readLineHeight(WidgetTester tester) {
  final state = tester.state<TerminalViewState>(find.byType(TerminalView));

  final lineHeight = state.renderTerminal.lineHeight;

  return lineHeight;
}

Future<void> _scrollBy({
  required WidgetTester tester,
  required double pixels,
}) async {
  final center = tester.getCenter(find.byType(TerminalView));
  final pointer = TestPointer(1, PointerDeviceKind.mouse);

  await tester.sendEventToBinding(pointer.hover(center));
  await tester.sendEventToBinding(pointer.scroll(Offset(0, pixels)));
  await tester.pump();
}

/// Scrolls one line per event, down for a positive [lineCount], up for a
/// negative one, at the line height the view has now.
Future<void> _scrollLines({
  required WidgetTester tester,
  required int lineCount,
}) async {
  final lineHeight = _readLineHeight(tester);
  final double stepPixels;

  if (lineCount > 0) {
    stepPixels = lineHeight;
  } else {
    stepPixels = -lineHeight;
  }

  final stepCount = lineCount.abs();

  for (var i = 0; i < stepCount; i++) {
    await _scrollBy(tester: tester, pixels: stepPixels);
  }
}

Future<void> _pinScrollAfterRebuild(WidgetTester tester) async {
  final fixture = await _startProgramThatOwnsWheel(tester);

  await _scrollLines(tester: tester, lineCount: -10);

  final scrollUpReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(
    scrollUpReports.upCount,
    10,
    reason: 'the fixture never scrolled the program up',
  );

  fixture.mouseHandler.events.clear();
  await _pumpView(tester: tester, terminal: fixture.terminal);
  await _scrollLines(tester: tester, lineCount: 1);

  final nudgeReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(nudgeReports.upCount, 0, reason: 'a scroll down sent wheel-up');
  expect(nudgeReports.downCount, 1);
}

Future<void> _pinScrollAfterZoom(WidgetTester tester) async {
  final fixture = await _startProgramThatOwnsWheel(tester);
  final startLineHeight = _readLineHeight(tester);

  await _scrollLines(tester: tester, lineCount: -10);

  final scrollUpReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(
    scrollUpReports.upCount,
    10,
    reason: 'the fixture never scrolled the program up',
  );

  fixture.mouseHandler.events.clear();
  await _pumpView(
    tester: tester,
    terminal: fixture.terminal,
    fontSize: _zoomedFontSize,
  );

  final zoomedLineHeight = _readLineHeight(tester);

  expect(
    zoomedLineHeight,
    lessThan(startLineHeight),
    reason: 'the zoom never changed the line height',
  );

  await _scrollLines(tester: tester, lineCount: 1);

  final nudgeReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(nudgeReports.upCount, 0, reason: 'a scroll down sent wheel-up');
  expect(nudgeReports.downCount, 1);
}

Future<void> _pinScrollAfterModeFlip(WidgetTester tester) async {
  final fixture = await _startProgramThatOwnsWheel(tester);

  await _scrollLines(tester: tester, lineCount: -3);

  final scrollUpReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(
    scrollUpReports.upCount,
    3,
    reason: 'the fixture never scrolled the program up',
  );

  fixture.mouseHandler.events.clear();

  // Both before the next frame, so the view is built once, still owning the
  // wheel.
  fixture.terminal.write('\x1b[?1000l');
  fixture.terminal.write('\x1b[?1000h');
  await tester.pump();

  await _scrollLines(tester: tester, lineCount: 1);

  final nudgeReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(nudgeReports.upCount, 0, reason: 'a scroll down sent wheel-up');
  expect(nudgeReports.downCount, 1);
}

Future<void> _pinPartialLinesAddUp(WidgetTester tester) async {
  final fixture = await _startProgramThatOwnsWheel(tester);
  final halfLinePixels = _readLineHeight(tester) / 2;

  await _scrollBy(tester: tester, pixels: halfLinePixels);

  final firstHalfCount = fixture.mouseHandler.events.length;

  expect(firstHalfCount, 0, reason: 'half a line sent a report');

  await _scrollBy(tester: tester, pixels: halfLinePixels);

  final wholeLineReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(wholeLineReports.downCount, 1);
  expect(wholeLineReports.upCount, 0);
}

/// A host may rebuild the view between every two events of a slow trackpad
/// scroll; the movement under a line must still add up to one.
Future<void> _pinPartialLineSurvivesRebuild(WidgetTester tester) async {
  final fixture = await _startProgramThatOwnsWheel(tester);
  final halfLinePixels = _readLineHeight(tester) / 2;

  await _scrollBy(tester: tester, pixels: halfLinePixels);

  final firstHalfCount = fixture.mouseHandler.events.length;

  expect(firstHalfCount, 0, reason: 'half a line sent a report');

  await _pumpView(tester: tester, terminal: fixture.terminal);
  await _scrollBy(tester: tester, pixels: halfLinePixels);

  final wholeLineReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(
    wholeLineReports.downCount,
    1,
    reason: 'the rebuild dropped the half line already scrolled',
  );
  expect(wholeLineReports.upCount, 0);
}

Future<void> _pinCapDropsExcess(WidgetTester tester) async {
  final fixture = await _startProgramThatOwnsWheel(tester);
  final lineHeight = _readLineHeight(tester);

  await _scrollBy(tester: tester, pixels: lineHeight * _spinLineCount);

  final spinReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(
    spinReports.downCount,
    TerminalScrollGestureHandler.maxLinesPerScrollEvent,
  );

  fixture.mouseHandler.events.clear();
  await _scrollBy(tester: tester, pixels: lineHeight);

  final nextLineReports = _WheelReports.count(fixture.mouseHandler.events);

  expect(
    nextLineReports.downCount,
    1,
    reason: 'the lines the cap dropped were queued instead',
  );
}

/// What a test drives: the terminal, and the recorder of every report it sent.
class _WheelFixture {
  _WheelFixture({required this.terminal, required this.mouseHandler});

  final Terminal terminal;

  final _RecordingMouseHandler mouseHandler;
}

/// How many wheel-up and wheel-down reports a list of mouse events holds.
class _WheelReports {
  _WheelReports({required this.upCount, required this.downCount});

  factory _WheelReports.count(List<TerminalMouseEvent> events) {
    var upCount = 0;
    var downCount = 0;

    for (final event in events) {
      if (event.button == TerminalMouseButton.wheelUp) {
        upCount++;
      }

      if (event.button == TerminalMouseButton.wheelDown) {
        downCount++;
      }
    }

    final reports = _WheelReports(upCount: upCount, downCount: downCount);

    return reports;
  }

  final int upCount;

  final int downCount;
}

/// Records every mouse event the program would have received.
class _RecordingMouseHandler implements TerminalMouseHandler {
  final List<TerminalMouseEvent> events = [];

  @override
  String? call(TerminalMouseEvent event) {
    events.add(event);

    // A report string, so the terminal treats the event as handled and never
    // falls back to arrow keys: every scroll line lands in [events].
    return '';
  }
}
