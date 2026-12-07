import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart' show clockProvider;

/// Rebuilds [builder] each second with the time left until [deadline], by
/// the app clock. The time left never goes below zero.
class CrossChainCountdown extends ConsumerStatefulWidget {
  const CrossChainCountdown({
    super.key,
    required this.deadline,
    required this.builder,
  });

  final DateTime deadline;
  final Widget Function(BuildContext context, Duration left) builder;

  @override
  ConsumerState<CrossChainCountdown> createState() =>
      _CrossChainCountdownState();
}

class _CrossChainCountdownState extends ConsumerState<CrossChainCountdown> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(CrossChainCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.deadline != widget.deadline) _start();
  }

  void _start() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      // Nothing left to count: the last frame shows zero.
      if (_left() == Duration.zero) _tick?.cancel();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Duration _left() {
    final left = widget.deadline.difference(ref.read(clockProvider).now());
    return left.isNegative ? Duration.zero : left;
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _left());
}
