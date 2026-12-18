import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import '_support/tolerant_golden_comparator.dart';

/// Flutter loads this file before the suite and runs [testMain] through it,
/// which is the sanctioned place to swap the golden comparator.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final defaultComparator = goldenFileComparator as LocalFileComparator;

  // Without a file name at the end, the pictures would be looked for one folder
  // too high.
  final testFile = Uri.parse(
    '${defaultComparator.basedir}flutter_test_config.dart',
  );

  goldenFileComparator = TolerantGoldenComparator(testFile);

  await testMain();
}
