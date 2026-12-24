import 'dart:math' show max, min;
import 'dart:ui';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:xterm/src/core/buffer/buffer.dart';
import 'package:xterm/src/core/buffer/cell_offset.dart';
import 'package:xterm/src/core/buffer/line.dart';
import 'package:xterm/src/core/buffer/range.dart';
import 'package:xterm/src/core/buffer/segment.dart';
import 'package:xterm/src/core/mouse/button.dart';
import 'package:xterm/src/core/mouse/button_state.dart';
import 'package:xterm/src/core/mouse/mode.dart';
import 'package:xterm/src/terminal.dart';
import 'package:xterm/src/ui/controller.dart';
import 'package:xterm/src/ui/cursor_type.dart';
import 'package:xterm/src/ui/painter.dart';
import 'package:xterm/src/ui/selection_mode.dart';
import 'package:xterm/src/ui/terminal_size.dart';
import 'package:xterm/src/ui/terminal_text_style.dart';
import 'package:xterm/src/ui/terminal_theme.dart';
import 'package:xterm/src/utils/circular_buffer.dart';

typedef EditableRectCallback = void Function(Rect rect, Rect caretRect);

class RenderTerminal extends RenderBox with RelayoutWhenSystemFontsChangeMixin {
  RenderTerminal({
    required Terminal terminal,
    required TerminalController controller,
    required ViewportOffset offset,
    required EdgeInsets padding,
    required bool autoResize,
    required TerminalStyle textStyle,
    required TextScaler textScaler,
    required double devicePixelRatio,
    required TerminalTheme theme,
    required FocusNode focusNode,
    required TerminalCursorType cursorType,
    required bool alwaysShowCursor,
    EditableRectCallback? onEditableRect,
    String? composingText,
  })  : _terminal = terminal,
        _controller = controller,
        _offset = offset,
        _padding = padding,
        _autoResize = autoResize,
        _focusNode = focusNode,
        _cursorType = cursorType,
        _alwaysShowCursor = alwaysShowCursor,
        _onEditableRect = onEditableRect,
        _composingText = composingText,
        _painter = TerminalPainter(
          theme: theme,
          textStyle: textStyle,
          textScaler: textScaler,
          devicePixelRatio: devicePixelRatio,
        );

  Terminal _terminal;
  set terminal(Terminal terminal) {
    if (_terminal == terminal) {
      return;
    }

    if (attached) {
      _terminal.removeListener(_onTerminalChange);
    }

    _terminal = terminal;

    if (attached) {
      _terminal.addListener(_onTerminalChange);
    }

    _resizeTerminalIfNeeded();
    markNeedsLayout();
  }

  TerminalController _controller;
  set controller(TerminalController controller) {
    if (_controller == controller) {
      return;
    }

    if (attached) {
      _controller.removeListener(_onControllerUpdate);
    }

    _controller = controller;

    if (attached) {
      _controller.addListener(_onControllerUpdate);
    }

    markNeedsLayout();
  }

  ViewportOffset _offset;
  set offset(ViewportOffset value) {
    if (value == _offset) {
      return;
    }

    if (attached) {
      _offset.removeListener(_onScroll);
    }

    _offset = value;

    if (attached) {
      _offset.addListener(_onScroll);
    }

    markNeedsLayout();
  }

  EdgeInsets _padding;
  set padding(EdgeInsets value) {
    if (value == _padding) {
      return;
    }

    _padding = value;
    markNeedsLayout();
  }

  bool _autoResize;
  set autoResize(bool value) {
    if (value == _autoResize) {
      return;
    }

    _autoResize = value;
    markNeedsLayout();
  }

  set textStyle(TerminalStyle value) {
    if (value == _painter.textStyle) {
      return;
    }

    _painter.textStyle = value;
    markNeedsLayout();
  }

  set textScaler(TextScaler value) {
    if (value == _painter.textScaler) {
      return;
    }

    _painter.textScaler = value;
    markNeedsLayout();
  }

  /// The display's device pixels per logical pixel. Changing it re-measures the
  /// cell, which can change the terminal's size in cells — so it relayouts.
  set devicePixelRatio(double value) {
    if (value == _painter.devicePixelRatio) {
      return;
    }

    _painter.devicePixelRatio = value;
    markNeedsLayout();
  }

  set theme(TerminalTheme value) {
    if (value == _painter.theme) {
      return;
    }

    _painter.theme = value;
    markNeedsPaint();
  }

  FocusNode _focusNode;
  set focusNode(FocusNode value) {
    if (value == _focusNode) {
      return;
    }

    if (attached) {
      _focusNode.removeListener(_onFocusChange);
    }

    _focusNode = value;

    if (attached) {
      _focusNode.addListener(_onFocusChange);
    }

    markNeedsPaint();
  }

  TerminalCursorType _cursorType;
  set cursorType(TerminalCursorType value) {
    if (value == _cursorType) {
      return;
    }

    _cursorType = value;
    markNeedsPaint();
  }

  bool _alwaysShowCursor;
  set alwaysShowCursor(bool value) {
    if (value == _alwaysShowCursor) {
      return;
    }

    _alwaysShowCursor = value;
    markNeedsPaint();
  }

  EditableRectCallback? _onEditableRect;
  set onEditableRect(EditableRectCallback? value) {
    if (value == _onEditableRect) {
      return;
    }

    _onEditableRect = value;
    markNeedsLayout();
  }

  String? _composingText;
  set composingText(String? value) {
    if (value == _composingText) {
      return;
    }

    _composingText = value;
    markNeedsPaint();
  }

  TerminalSize? _viewportSize;

  final TerminalPainter _painter;

  var _stickToBottom = true;

  /// The buffer the last layout showed, so a switch between the main and the
  /// alternate screen is told apart from ordinary output.
  Buffer? _laidOutBuffer;

  /// Whether a program had the mouse at the last layout, so the moment one
  /// takes it is told apart from one holding it.
  var _isMouseTakenAtLayout = false;

  /// The lines the last layout read [_droppedCountAtLayout] from. A new
  /// terminal, or the other screen's lines, start a count of their own.
  IndexAwareCircularBuffer<BufferLine>? _countedLines;

  int _droppedCountAtLayout = 0;

  /// The drag happening RIGHT NOW: the anchor it started from and the last
  /// pointer position it was extended to, both null between drags.
  ///
  /// Held so a viewport SCROLL can extend the selection again without the
  /// pointer moving. The position is view-local, so once [_scrollOffset] moves it
  /// resolves to a different cell — which is what lets one drag keep selecting
  /// across several pages instead of stopping at the edge of the view.
  ///
  /// The anchor is BORROWED, never owned: whoever called [selectCharactersFrom]
  /// disposes it, and [endDragSelection] drops this reference before that can
  /// happen.
  CellAnchor? _dragFromAnchor;

  Offset? _dragToOffset;

  void _onScroll() {
    _stickToBottom = _scrollOffset >= _maxScrollExtent;

    _extendDragSelectionForScroll();

    markNeedsLayout();
    _notifyEditableRect();
  }

  /// Re-runs the live drag against the scroll position it just moved to.
  ///
  /// Without this the far end of the selection stays on the cell the pointer last
  /// touched, so scrolling with the button held slides the view out from under a
  /// selection that no longer grows.
  void _extendDragSelectionForScroll() {
    final fromAnchor = _dragFromAnchor;

    if (fromAnchor == null) {
      return;
    }

    final toOffset = _dragToOffset;

    if (toOffset == null) {
      return;
    }

    if (!_isAnchorSelectable(fromAnchor)) {
      return;
    }

    final fromPosition = _resolveDragFromPosition(fromAnchor);

    _selectCharactersFromCell(fromPosition, toOffset);
  }

  /// Whether [anchor] still names a line of the buffer now being selected in.
  ///
  /// Two ways it stops doing so. The scrollback can evict the line the drag
  /// began on, which leaves the anchor detached. And a full-screen program can
  /// switch buffers mid-drag: the line stays attached to the screen it came
  /// from, so the anchor keeps reporting a row that the CURRENT buffer may not
  /// have — reading it would index past the end.
  ///
  /// Two comparisons and no allocation, because a drag re-checks this on every
  /// pointer move and on every scroll tick while output is pouring in.
  bool _isAnchorSelectable(CellAnchor anchor) {
    if (!anchor.attached) {
      return false;
    }

    final row = anchor.offset.y;

    final lines = _terminal.buffer.lines;

    if (row < 0 || row >= lines.length) {
      return false;
    }

    // In range is not the same as in THIS buffer — a short alt screen overlaps
    // the low rows of a long scrollback.
    final sameLine = identical(lines[row], anchor.line);

    return sameLine;
  }

  /// Stops a drag from tracking the viewport, once the button is released.
  ///
  /// The SELECTION stays exactly as it is; only the link between it and the
  /// scroll position goes, so scrolling afterwards reads as ordinary scrolling
  /// rather than as more dragging.
  void endDragSelection() {
    _dragFromAnchor = null;
    _dragToOffset = null;
  }

  void _onFocusChange() {
    _markCursorNeedsPaint();
  }

  /// The visible lines as last painted, drawn again while only the cursor
  /// changes: a focus change only changes the cursor's look, and repainting
  /// every line for it cost a frame its paint time. Every other repaint
  /// request drops it, through [markNeedsPaint].
  Picture? _linesPicture;

  /// The paint offset [_linesPicture] was recorded at.
  Offset _linesPictureOffset = Offset.zero;

  @override
  void markNeedsPaint() {
    _dropLinesPicture();
    super.markNeedsPaint();
  }

  /// Repaints for a change only the cursor shows, keeping [_linesPicture].
  void _markCursorNeedsPaint() {
    super.markNeedsPaint();
  }

  void _dropLinesPicture() {
    final linesPicture = _linesPicture;

    if (linesPicture == null) {
      return;
    }

    linesPicture.dispose();
    _linesPicture = null;
  }

  /// The visible lines from [firstLine] to [lastLine] as a picture: the
  /// recorded one while it is current, else recorded afresh at [offset].
  Picture _resolveLinesPicture({
    required Offset offset,
    required int firstLine,
    required int lastLine,
  }) {
    final recordedPicture = _linesPicture;

    if (recordedPicture != null && offset == _linesPictureOffset) {
      return recordedPicture;
    }

    _dropLinesPicture();

    final recorder = PictureRecorder();
    final linesCanvas = Canvas(recorder);
    final lines = _terminal.buffer.lines;
    final charHeight = _painter.cellSize.height;

    for (var i = firstLine; i <= lastLine; i++) {
      final lineTop = (i * charHeight + _lineOffset).truncateToDouble();

      _painter.paintLine(linesCanvas, offset.translate(0, lineTop), lines[i]);
    }

    final picture = recorder.endRecording();

    _linesPicture = picture;
    _linesPictureOffset = offset;

    return picture;
  }

  /// Wall-clock milliseconds of the last output-driven relayout that passed
  /// the throttle gate in [_onTerminalChange]. Zero = never gated yet, so the
  /// first throttled change always lays out immediately.
  int _lastOutputLayoutMs = 0;

  void _onTerminalChange() {
    // While the host caps the cadence (see
    // [TerminalController.outputRepaintInterval]), a change inside the
    // interval is simply not drawn — the next one past the interval is, and
    // clearing the interval notifies through the controller, so the final
    // state can never be left unpainted.
    final interval = _controller.outputRepaintInterval;

    if (interval != null) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;

      if (nowMs - _lastOutputLayoutMs < interval.inMilliseconds) {
        return;
      }

      _lastOutputLayoutMs = nowMs;
    }

    markNeedsLayout();
    _notifyEditableRect();
  }

  void _onControllerUpdate() {
    markNeedsLayout();
  }

  @override
  final isRepaintBoundary = true;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _offset.addListener(_onScroll);
    _terminal.addListener(_onTerminalChange);
    _controller.addListener(_onControllerUpdate);
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void detach() {
    super.detach();
    _offset.removeListener(_onScroll);
    _terminal.removeListener(_onTerminalChange);
    _controller.removeListener(_onControllerUpdate);
    _focusNode.removeListener(_onFocusChange);
  }

  @override
  void dispose() {
    _dropLinesPicture();
    super.dispose();
  }

  @override
  bool hitTestSelf(Offset position) {
    return true;
  }

  @override
  void systemFontsDidChange() {
    _painter.clearFontCache();
    super.systemFontsDidChange();
  }

  @override
  void performLayout() {
    size = constraints.biggest;

    _updateViewportSize();

    // Before [_updateScrollOffset]: after it, a fling in progress overwrites
    // the correction on its next tick.
    _keepTextUnderScrolledView();

    _updateScrollOffset();

    final buffer = _terminal.buffer;

    // A switch of screens starts at the newest line: the scroll position the
    // view had named rows of the buffer that is no longer showing.
    if (!identical(buffer, _laidOutBuffer)) {
      _laidOutBuffer = buffer;
      _stickToBottom = true;
    }

    // A program that takes the mouse starts at the newest line too: a click on
    // a row of the history would be reported as a row the program no longer
    // shows.
    final isMouseTaken = _terminal.mouseMode != MouseMode.none;

    if (isMouseTaken && !_isMouseTakenAtLayout) {
      _stickToBottom = true;
    }

    _isMouseTakenAtLayout = isMouseTaken;

    if (_stickToBottom) {
      _offset.correctBy(_maxScrollExtent - _scrollOffset);
    }
  }

  /// Moves a view scrolled up into the history up by the lines the buffer
  /// dropped from its front since the last layout, so the text under it stays
  /// put once the scrollback is full. Never above the first line: once the
  /// lines on screen are dropped too, the view rests on the oldest left.
  void _keepTextUnderScrolledView() {
    final lines = _terminal.buffer.lines;
    final droppedCount = lines.droppedCount;
    final droppedSinceLayout = droppedCount - _droppedCountAtLayout;
    final isSameLines = identical(lines, _countedLines);

    // Saved on every layout, at the bottom too, so a later scroll up counts
    // from then.
    _countedLines = lines;
    _droppedCountAtLayout = droppedCount;

    if (_stickToBottom) {
      return;
    }

    if (!isSameLines) {
      return;
    }

    if (droppedSinceLayout <= 0) {
      return;
    }

    final droppedPixels = droppedSinceLayout * lineHeight;
    final correctionPixels = min(droppedPixels, _scrollOffset);

    _offset.correctBy(-correctionPixels);
  }

  /// Total height of the terminal in pixels. Includes scrollback buffer.
  double get _terminalHeight =>
      _terminal.buffer.lines.length * _painter.cellSize.height;

  /// The distance from the top of the terminal to the top of the viewport.
  // double get _scrollOffset => _offset.pixels;
  double get _scrollOffset {
    // return _offset.pixels ~/ _painter.cellSize.height * _painter.cellSize.height;
    return _offset.pixels;
  }

  /// The height of a terminal line in pixels. This includes the line spacing.
  /// Height of the entire terminal is expected to be a multiple of this value.
  double get lineHeight => _painter.cellSize.height;

  /// Get the top-left corner of the cell at [cellOffset] in pixels.
  Offset getOffset(CellOffset cellOffset) {
    final row = cellOffset.y;
    final col = cellOffset.x;
    final x = col * _painter.cellSize.width;
    final y = row * _painter.cellSize.height;
    return Offset(x + _padding.left, y + _padding.top - _scrollOffset);
  }

  /// Get the [CellOffset] of the cell that [offset] is in.
  ///
  /// A non-finite [offset] resolves to the origin cell instead of throwing: a
  /// degenerate ancestor transform — a display being reconfigured under a
  /// running window — turns converted coordinates into NaN or infinity, and
  /// `~/` throws on both, which would abort whichever gesture asked. One event
  /// lands on a wrong cell while layout settles; the next one is correct.
  CellOffset getCellOffset(Offset offset) {
    var localOffset = offset;
    if (!localOffset.isFinite) {
      localOffset = Offset.zero;
    }

    final x = localOffset.dx - _padding.left;
    final y = localOffset.dy - _padding.top + _scrollOffset;
    final row = y ~/ _painter.cellSize.height;
    final col = x ~/ _painter.cellSize.width;
    return CellOffset(
      col.clamp(0, _terminal.viewWidth - 1),
      row.clamp(0, _terminal.buffer.lines.length - 1),
    );
  }

  /// Selects entire words in the terminal that contains [from] and [to].
  void selectWord(Offset from, [Offset? to]) {
    final fromOffset = getCellOffset(from);
    final fromBoundary = _terminal.buffer.getWordBoundary(fromOffset);

    if (fromBoundary == null) {
      return;
    }

    if (to == null) {
      _controller.setSelection(
        _terminal.buffer.createAnchorFromOffset(fromBoundary.begin),
        _terminal.buffer.createAnchorFromOffset(fromBoundary.end),
        mode: SelectionMode.line,
      );
    } else {
      final toOffset = getCellOffset(to);
      final toBoundary = _terminal.buffer.getWordBoundary(toOffset);

      if (toBoundary == null) {
        return;
      }

      final range = fromBoundary.merge(toBoundary);
      _controller.setSelection(
        _terminal.buffer.createAnchorFromOffset(range.begin),
        _terminal.buffer.createAnchorFromOffset(range.end),
        mode: SelectionMode.line,
      );
    }
  }

  /// Selects the whole LOGICAL line under [from] — the soft-wrapped chain of
  /// rows resolved by [Buffer.getLineBoundary], not just the visual row. When
  /// [to] is given, extends over both lines' boundaries merged.
  void selectLine(Offset from, [Offset? to]) {
    final fromOffset = getCellOffset(from);
    final fromBoundary = _terminal.buffer.getLineBoundary(fromOffset);
    if (fromBoundary == null) return;
    if (to == null) {
      _controller.setSelection(
        _terminal.buffer.createAnchorFromOffset(fromBoundary.begin),
        _terminal.buffer.createAnchorFromOffset(fromBoundary.end),
        mode: SelectionMode.line,
      );
    } else {
      final toOffset = getCellOffset(to);
      final toBoundary = _terminal.buffer.getLineBoundary(toOffset);
      if (toBoundary == null) return;
      final range = fromBoundary.merge(toBoundary);
      _controller.setSelection(
        _terminal.buffer.createAnchorFromOffset(range.begin),
        _terminal.buffer.createAnchorFromOffset(range.end),
        mode: SelectionMode.line,
      );
    }
  }

  /// Selects characters in the terminal that starts from [from] to [to]. At
  /// least one cell is selected even if [from] and [to] are same.
  void selectCharacters(Offset from, [Offset? to]) {
    final fromPosition = getCellOffset(from);
    _selectCharactersFromCell(fromPosition, to);
  }

  /// The cell under [offset], as an ANCHOR bound to the buffer line holding it.
  ///
  /// The caller OWNS the returned anchor and must [CellAnchor.dispose] it, or the
  /// line goes on holding a reference to it for as long as the line lives.
  ///
  /// Pair with [selectCharactersFrom] to extend ONE selection over several
  /// updates — a drag. Two things move a start position out from under such a
  /// caller and an anchor survives both: the view SCROLLING, which changes what a
  /// view-local [Offset] resolves to, and the scrollback EVICTING its oldest
  /// lines, which shifts every row index below them.
  CellAnchor createSelectionAnchor(Offset offset) {
    final position = getCellOffset(offset);
    final anchor = _terminal.buffer.createAnchorFromOffset(position);

    return anchor;
  }

  /// Selects characters from [fromAnchor] to the cell under [to]. At least one
  /// cell is selected even if the two resolve to the same.
  ///
  /// Does nothing once [fromAnchor] has DETACHED — the line it named has been
  /// evicted from the scrollback, so there is no start left to select from.
  ///
  /// Each call also becomes the drag the viewport tracks, so scrolling with the
  /// button held keeps extending this same selection; [endDragSelection] ends
  /// that when the button comes up.
  void selectCharactersFrom(CellAnchor fromAnchor, [Offset? to]) {
    if (!_isAnchorSelectable(fromAnchor)) {
      return;
    }

    _dragFromAnchor = fromAnchor;
    _dragToOffset = to;

    final fromPosition = _resolveDragFromPosition(fromAnchor);

    _selectCharactersFromCell(fromPosition, to);
  }

  /// Where the live drag extends FROM: the controller's own selection base
  /// while one is live, else [fromAnchor]'s cell.
  ///
  /// On the main screen the two are the same cell — every update re-creates
  /// the controller's base from this same anchor. They differ when the
  /// EMBEDDER re-bases the selection mid-drag (see
  /// [TerminalController.selectionBaseAnchor]): the alternate screen repaints
  /// cells in place, so [fromAnchor] stays on a row whose text has scrolled
  /// away, and only the embedder knows how far it moved. Preferring the
  /// controller's base lets that re-base hold instead of being stomped by the
  /// next pointer move or viewport scroll.
  CellOffset _resolveDragFromPosition(CellAnchor fromAnchor) {
    final selectionBase = _controller.selectionBaseAnchor;

    if (selectionBase != null) {
      return selectionBase.offset;
    }

    return fromAnchor.offset;
  }

  void _selectCharactersFromCell(CellOffset fromPosition, Offset? to) {
    if (to == null) {
      _controller.setSelection(
        _terminal.buffer.createAnchorFromOffset(fromPosition),
        _terminal.buffer.createAnchorFromOffset(fromPosition),
      );
    } else {
      var toPosition = getCellOffset(to);
      if (toPosition.x >= fromPosition.x) {
        toPosition = CellOffset(toPosition.x + 1, toPosition.y);
      }
      _controller.setSelection(
        _terminal.buffer.createAnchorFromOffset(fromPosition),
        _terminal.buffer.createAnchorFromOffset(toPosition),
      );
    }
  }

  /// Send a mouse event at [offset] with [button] being currently in [buttonState].
  bool mouseEvent(
    TerminalMouseButton button,
    TerminalMouseButtonState buttonState,
    Offset offset,
  ) {
    final position = getCellOffset(offset);

    final handled = _terminal.mouseInput(button, buttonState, position);

    return handled;
  }

  void _notifyEditableRect() {
    final cursor = localToGlobal(cursorOffset);

    final rect = Rect.fromLTRB(
      cursor.dx,
      cursor.dy,
      size.width,
      cursor.dy + _painter.cellSize.height,
    );

    final caretRect = cursor & _painter.cellSize;

    _onEditableRect?.call(rect, caretRect);
  }

  /// Update the viewport size in cells based on the current widget size in
  /// pixels.
  void _updateViewportSize() {
    if (size <= _painter.cellSize) {
      return;
    }

    final viewportSize = TerminalSize(
      size.width ~/ _painter.cellSize.width,
      _viewportHeight ~/ _painter.cellSize.height,
    );

    if (_viewportSize != viewportSize) {
      _viewportSize = viewportSize;
      _resizeTerminalIfNeeded();
    }
  }

  /// Notify the underlying terminal that the viewport size has changed.
  void _resizeTerminalIfNeeded() {
    if (_autoResize && _viewportSize != null) {
      _terminal.resize(
        _viewportSize!.width,
        _viewportSize!.height,
        _painter.cellSize.width.round(),
        _painter.cellSize.height.round(),
      );
    }
  }

  /// Update the scroll offset based on the current terminal state. This should
  /// be called in [performLayout] after the viewport size has been updated.
  void _updateScrollOffset() {
    _offset.applyViewportDimension(_viewportHeight);
    _offset.applyContentDimensions(0, _maxScrollExtent);
  }

  bool get _isComposingText {
    final composingText = _composingText;

    if (composingText == null) {
      return false;
    }

    final isComposing = composingText.isNotEmpty;

    return isComposing;
  }

  bool get _shouldShowCursor {
    if (_terminal.cursorVisibleMode) {
      return true;
    }

    if (_alwaysShowCursor) {
      return true;
    }

    return _isComposingText;
  }

  double get _viewportHeight {
    return size.height - _padding.vertical;
  }

  /// The same on both screens: the alternate screen keeps history too. Who gets
  /// the wheel there is [TerminalScrollGestureHandler]'s decision.
  double get _maxScrollExtent {
    final scrollableHeight = _terminalHeight - _viewportHeight;

    final extent = max(scrollableHeight, 0.0);

    return extent;
  }

  double get _lineOffset {
    return -_scrollOffset + _padding.top;
  }

  /// The offset of the cursor from the top left corner of this render object.
  Offset get cursorOffset {
    return Offset(
      _terminal.buffer.cursorX * _painter.cellSize.width,
      _terminal.buffer.absoluteCursorY * _painter.cellSize.height + _lineOffset,
    );
  }

  Size get cellSize {
    return _painter.cellSize;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _paint(context, offset);
    context.setWillChangeHint();
  }

  void _paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;

    final lines = _terminal.buffer.lines;
    final charHeight = _painter.cellSize.height;

    final firstLineOffset = _scrollOffset - _padding.top;
    final lastLineOffset = _scrollOffset + size.height + _padding.bottom;

    final firstLine = firstLineOffset ~/ charHeight;
    final lastLine = lastLineOffset ~/ charHeight;

    final effectFirstLine = firstLine.clamp(0, lines.length - 1);
    final effectLastLine = lastLine.clamp(0, lines.length - 1);

    final linesPicture = _resolveLinesPicture(
      offset: offset,
      firstLine: effectFirstLine,
      lastLine: effectLastLine,
    );

    canvas.drawPicture(linesPicture);

    if (_terminal.buffer.absoluteCursorY >= effectFirstLine &&
        _terminal.buffer.absoluteCursorY <= effectLastLine) {
      if (_isComposingText) {
        _paintComposingText(canvas, offset + cursorOffset);
      }

      if (_shouldShowCursor) {
        _painter.paintCursor(
          canvas,
          offset + cursorOffset,
          cursorType: _cursorType,
          hasFocus: _focusNode.hasFocus,
        );
      }
    }

    _paintHighlights(
      canvas,
      _controller.highlights,
      effectFirstLine,
      effectLastLine,
    );

    // The bool first: it is a field read, while `selection` builds a BufferRange
    // from two anchors on every call.
    if (_controller.selectionVisible && _controller.selection != null) {
      _paintSelection(
        canvas,
        _controller.selection!,
        effectFirstLine,
        effectLastLine,
      );
    }
  }

  /// Paints the text that is currently being composed in IME to [canvas] at
  /// [offset]. [offset] is usually the cursor position.
  void _paintComposingText(Canvas canvas, Offset offset) {
    final composingText = _composingText;
    if (composingText == null) {
      return;
    }

    final style = _painter.textStyle.toTextStyle(
      color: _painter.resolveForegroundColor(_terminal.cursor.foreground),
      backgroundColor: _painter.theme.background,
      underline: true,
    );

    final builder = ParagraphBuilder(style.getParagraphStyle());
    builder.addPlaceholder(
      offset.dx,
      _painter.cellSize.height,
      PlaceholderAlignment.middle,
    );
    builder.pushStyle(
      style.getTextStyle(textScaler: _painter.textScaler),
    );
    builder.addText(composingText);

    final paragraph = builder.build();
    paragraph.layout(ParagraphConstraints(width: size.width));

    canvas.drawParagraph(paragraph, Offset(0, offset.dy));
  }

  void _paintSelection(
    Canvas canvas,
    BufferRange selection,
    int firstLine,
    int lastLine,
  ) {
    for (final segment in selection.toSegments()) {
      if (segment.line >= _terminal.buffer.lines.length) {
        break;
      }

      if (segment.line < firstLine) {
        continue;
      }

      if (segment.line > lastLine) {
        break;
      }

      _paintSegment(canvas, segment, _painter.theme.selection);
    }
  }

  void _paintHighlights(
    Canvas canvas,
    List<TerminalHighlight> highlights,
    int firstLine,
    int lastLine,
  ) {
    for (var highlight in _controller.highlights) {
      final range = highlight.range?.normalized;

      if (range == null ||
          range.begin.y > lastLine ||
          range.end.y < firstLine) {
        continue;
      }

      for (var segment in range.toSegments()) {
        if (segment.line < firstLine) {
          continue;
        }

        if (segment.line > lastLine) {
          break;
        }

        _paintSegment(canvas, segment, highlight.color);
      }
    }
  }

  @pragma('vm:prefer-inline')
  void _paintSegment(Canvas canvas, BufferSegment segment, Color color) {
    final start = segment.start ?? 0;
    final end = segment.end ?? _terminal.viewWidth;

    final startOffset = Offset(
      start * _painter.cellSize.width,
      segment.line * _painter.cellSize.height + _lineOffset,
    );

    _painter.paintHighlight(canvas, startOffset, end - start, color);
  }
}
