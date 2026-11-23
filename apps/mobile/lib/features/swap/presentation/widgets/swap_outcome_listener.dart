import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/routes.dart';

import '../providers/swap_execution_provider.dart';
import '../screens/swap_outcome_unknown_screen.dart';

/// Shows the outcome of a swap whose confirm sheet went away before it
/// arrived: the success screen, the outcome-unknown screen, or the error.
///
/// While the sheet is on screen it shows the outcome itself and marks it
/// handled, so this listener stays quiet.
class SwapOutcomeListener extends ConsumerStatefulWidget {
  const SwapOutcomeListener({
    super.key,
    required this.child,
    this.navigatorKey,
  });

  final Widget child;

  /// The navigator to show the outcome on; the app's root one by default.
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  ConsumerState<SwapOutcomeListener> createState() =>
      _SwapOutcomeListenerState();
}

class _SwapOutcomeListenerState extends ConsumerState<SwapOutcomeListener> {
  void _show() {
    final execution = ref.read(swapExecutionProvider);
    if (execution == null || execution.running || execution.handled) return;
    final context = (widget.navigatorKey ?? rootNavigatorKey)
        .currentState
        ?.overlay
        ?.context;
    if (context == null) return;
    ref.read(swapExecutionProvider.notifier).markHandled();
    showSwapOutcome(context, execution);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(swapExecutionProvider, (_, next) {
      if (next == null || next.running || next.handled) return;
      // After the sheet's own continuation, which marks it handled when the
      // sheet is still there.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _show();
      });
    });
    return widget.child;
  }
}
