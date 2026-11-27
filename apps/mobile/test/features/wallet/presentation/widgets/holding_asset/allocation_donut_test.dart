import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/holding_asset/allocation_donut.dart';

/// The ring of the allocation: each part sweeps its share of the ring, a
/// small holding keeps a visible part, and the parts leave a gap between
/// them.
void main() {
  double sum(List<double> values) => values.fold(0, (a, b) => a + b);

  test('one holding fills the whole ring, with no gap', () {
    expect(AllocationDonut.sweepsFor([1]), [2 * math.pi]);
  });

  test('the parts and their gaps close the ring', () {
    final sweeps = AllocationDonut.sweepsFor([0.5, 0.3, 0.2]);

    expect(sum(sweeps) + AllocationDonut.gap * 3, closeTo(2 * math.pi, 1e-9));
    expect(sweeps[0], greaterThan(sweeps[1]));
    expect(sweeps[1], greaterThan(sweeps[2]));
  });

  test('a small holding keeps the smallest part', () {
    final sweeps = AllocationDonut.sweepsFor([0.995, 0.005]);

    expect(sweeps[1], AllocationDonut.minSweep);
    expect(sum(sweeps) + AllocationDonut.gap * 2, closeTo(2 * math.pi, 1e-9));
  });
}
