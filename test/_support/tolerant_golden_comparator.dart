import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// The side of the blocks two pictures are compared in, in pixels. Half a
/// letter at the smallest size the tests draw: large enough to even out a
/// smoothed edge, small enough that a letter one pixel off still shows.
const int _blockSize = 4;

/// How far the average color of a block may be off on one channel, of 255,
/// before the block counts as different.
const int _maxChannelDifference = 32;

/// How many of a picture's blocks may be different, as a ratio where 1.0 is the
/// whole picture.
///
/// Measured between macOS and Ubuntu: none. Measured for real changes, text one
/// pixel off and slanted letters cut at their cell: 0.85% and up.
const double _maxDifferentBlocks = 0.001;

/// Accepts a picture drawn by another system's font engine.
///
/// macOS, Linux and Windows put a letter in the same place and smooth its edge
/// differently, most of all for bold and slanted text. Compared pixel by pixel,
/// the same screen drawn on macOS and on Ubuntu differs by 7 to 12%, more than
/// text that moved by a pixel. Averaged over small blocks the edges even out,
/// and what moved, changed its color or went missing does not.
class TolerantGoldenComparator extends LocalFileComparator {
  TolerantGoldenComparator(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final goldenBytes = await getGoldenBytes(golden);

    final differentBlocks = await measureDifferentBlocks(
      firstBytes: imageBytes,
      secondBytes: Uint8List.fromList(goldenBytes),
    );

    if (differentBlocks <= _maxDifferentBlocks) {
      return true;
    }

    final result = await GoldenFileComparator.compareLists(
      imageBytes,
      goldenBytes,
    );

    final failureText = await generateFailureOutput(result, golden, basedir);

    throw FlutterError(failureText);
  }
}

/// The share of blocks that look different in two encoded pictures, from 0.0 to
/// 1.0. Pictures of different sizes are different everywhere.
Future<double> measureDifferentBlocks({
  required Uint8List firstBytes,
  required Uint8List secondBytes,
}) async {
  final first = await _decodePixels(firstBytes);
  final second = await _decodePixels(secondBytes);

  if (first.width != second.width || first.height != second.height) {
    return 1.0;
  }

  var blockCount = 0;
  var differentCount = 0;

  for (var top = 0; top < first.height; top += _blockSize) {
    for (var left = 0; left < first.width; left += _blockSize) {
      blockCount++;

      final difference = _measureBlockDifference(
        first: first,
        second: second,
        left: left,
        top: top,
      );

      if (difference > _maxChannelDifference) {
        differentCount++;
      }
    }
  }

  final differentShare = differentCount / blockCount;

  return differentShare;
}

typedef _Pixels = ({int width, int height, Uint8List rgba});

Future<_Pixels> _decodePixels(Uint8List encodedBytes) async {
  final codec = await ui.instantiateImageCodec(encodedBytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;

  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);

  if (data == null) {
    throw StateError('the picture has no pixels');
  }

  final pixels = (
    width: image.width,
    height: image.height,
    rgba: data.buffer.asUint8List(),
  );

  image.dispose();
  codec.dispose();

  return pixels;
}

/// How far apart the average colors of one block are, on the channel where they
/// differ most. A block at the right or bottom edge can be smaller.
double _measureBlockDifference({
  required _Pixels first,
  required _Pixels second,
  required int left,
  required int top,
}) {
  final right = math.min(left + _blockSize, first.width);
  final bottom = math.min(top + _blockSize, first.height);
  final pixelCount = (right - left) * (bottom - top);

  var largestDifference = 0.0;

  for (var channel = 0; channel < 4; channel++) {
    var sumDifference = 0;

    for (var y = top; y < bottom; y++) {
      for (var x = left; x < right; x++) {
        final index = (y * first.width + x) * 4 + channel;
        sumDifference += first.rgba[index] - second.rgba[index];
      }
    }

    final averageDifference = sumDifference.abs() / pixelCount;

    if (averageDifference > largestDifference) {
      largestDifference = averageDifference;
    }
  }

  return largestDifference;
}
