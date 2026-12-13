import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The function called when the user scrolls the [InfiniteScrollView].
/// [movedPixels] is how far the view moved since the previous call, negative
/// for up.
typedef ScrollCallback = void Function(double movedPixels);

/// A [Scrollable] that can be scrolled infinitely in both directions. When
/// scroll happens, the [onScroll] callback is called with how far it moved.
///
/// Movement rather than position, so a receiver keeps no count of its own that
/// a rebuild, a swapped position or a new line height could leave out of step
/// with the offset.
class InfiniteScrollView extends StatelessWidget {
  const InfiniteScrollView({
    super.key,
    required this.onScroll,
    required this.child,
  });

  final ScrollCallback onScroll;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scrollable = Scrollable(
      physics: const _EventDrivenScrollPhysics(),
      viewportBuilder: _buildViewport,
    );

    return scrollable;
  }

  Widget _buildViewport(BuildContext context, ViewportOffset position) {
    final viewport = _InfiniteScrollView(
      position: position,
      onScroll: onScroll,
      child: child,
    );

    return viewport;
  }
}

class _InfiniteScrollView extends SingleChildRenderObjectWidget {
  const _InfiniteScrollView({
    // super.key,
    super.child,
    required this.position,
    required this.onScroll,
  });

  final ViewportOffset position;

  final ScrollCallback onScroll;

  @override
  RenderObject createRenderObject(BuildContext context) {
    final renderObject = _RenderInfiniteScrollView(
      position: position,
      onScroll: onScroll,
    );

    return renderObject;
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderInfiniteScrollView renderObject,
  ) {
    renderObject
      ..position = position
      ..onScroll = onScroll;
  }
}

class _RenderInfiniteScrollView extends RenderShiftedBox {
  _RenderInfiniteScrollView({
    RenderBox? child,
    required ViewportOffset position,
    required ScrollCallback onScroll,
  })  : _position = position,
        _scrollCallback = onScroll,
        super(child);

  ViewportOffset _position;

  /// Moves the same listener [attach] and [detach] move. A Scrollable swaps its
  /// position when its dependencies change and disposes the old one, so any
  /// other listener here leaves [_onScroll] on the dead position and registers
  /// it on nothing — the offset still moves and no scroll is ever reported
  /// again, silently, until the render object is re-attached.
  set position(ViewportOffset value) {
    if (_position == value) {
      return;
    }

    if (attached) {
      _position.removeListener(_onScroll);
    }

    _position = value;

    // The new position's offset is where movement is measured from, so the
    // swap itself reports none.
    _lastReportedPixels = _position.pixels;

    if (attached) {
      _position.addListener(_onScroll);
    }

    markNeedsLayout();
  }

  /// The offset the last report was measured to.
  double _lastReportedPixels = 0;

  ScrollCallback _scrollCallback;
  set onScroll(ScrollCallback value) {
    if (_scrollCallback == value) {
      return;
    }

    _scrollCallback = value;
    markNeedsLayout();
  }

  void _onScroll() {
    final pixels = _position.pixels;
    final movedPixels = pixels - _lastReportedPixels;

    _lastReportedPixels = pixels;
    _scrollCallback(movedPixels);
  }

  @override
  void attach(covariant PipelineOwner owner) {
    super.attach(owner);

    // Movement made while detached was never reported, and is not owed.
    _lastReportedPixels = _position.pixels;
    _position.addListener(_onScroll);
  }

  @override
  void detach() {
    super.detach();
    _position.removeListener(_onScroll);
  }

  @override
  void performLayout() {
    child?.layout(constraints, parentUsesSize: true);
    size = child?.size ?? Size.zero;
    _position.applyViewportDimension(size.height);
    _position.applyContentDimensions(double.negativeInfinity, double.infinity);
  }
}

/// Scroll physics for a viewport whose motion is converted into events for a
/// program, rather than moving content the user can see settle.
///
/// No ballistic phase: on an INFINITE extent a fling never meets a boundary,
/// so the platform's momentum simulation coasts on long after the fingers
/// lift — and every line it coasts through fires another event at the
/// program, which cannot be taken back. A gesture moves exactly as far as the
/// input carried it, the way a physical terminal's wheel does.
class _EventDrivenScrollPhysics extends ScrollPhysics {
  const _EventDrivenScrollPhysics({super.parent});

  @override
  _EventDrivenScrollPhysics applyTo(ScrollPhysics? ancestor) {
    final parentPhysics = buildParent(ancestor);
    final applied = _EventDrivenScrollPhysics(parent: parentPhysics);

    return applied;
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    return null;
  }
}
