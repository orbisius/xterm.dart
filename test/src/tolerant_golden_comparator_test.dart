import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

import '../_support/tolerant_golden_comparator.dart';

const _white = ui.Color(0xFFFFFFFF);
const _black = ui.Color(0xFF000000);

/// A black page with one white letter-sized box on every second cell.
Future<Uint8List> _drawBoxes({
  double offset = 0,
  ui.Color color = _white,
  int width = 160,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);

  final pagePaint = ui.Paint()..color = _black;
  final boxPaint = ui.Paint()..color = color;

  canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 320, 120), pagePaint);

  for (var top = 0; top < 120; top += 20) {
    for (var left = 0; left < 160; left += 20) {
      final box = ui.Rect.fromLTWH(left + offset, top + 4, 10, 10);
      canvas.drawRect(box, boxPaint);
    }
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(width, 120);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);

  if (data == null) {
    throw StateError('the picture was not encoded');
  }

  final encodedBytes = data.buffer.asUint8List();

  return encodedBytes;
}

/// The comparison has to let another system's smoothed edges through and stop
/// everything a person would call a change.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<double> measure(Future<Uint8List> changed) async {
    final original = await _drawBoxes();
    final changedBytes = await changed;

    final differentBlocks = await measureDifferentBlocks(
      firstBytes: original,
      secondBytes: changedBytes,
    );

    return differentBlocks;
  }

  test('the same picture has no different block', () async {
    expect(await measure(_drawBoxes()), 0);
  });

  test('an edge smoothed another way is no difference', () async {
    expect(await measure(_drawBoxes(offset: 0.3)), 0);
  });

  test('a letter one pixel off is a difference', () async {
    expect(await measure(_drawBoxes(offset: 1)), greaterThan(0.01));
  });

  test('another color is a difference', () async {
    const gray = ui.Color(0xFFC0C0C0);

    expect(await measure(_drawBoxes(color: gray)), greaterThan(0.01));
  });

  test('another size is different everywhere', () async {
    expect(await measure(_drawBoxes(width: 164)), 1);
  });
}
