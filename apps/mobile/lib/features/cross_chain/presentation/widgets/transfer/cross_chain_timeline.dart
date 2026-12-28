import 'package:flutter/material.dart';
import 'package:mooze_mobile/features/transaction_history/presentation/widgets/detail/tx_status_panel.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/widgets/glass/liquid_glass.dart';
import 'package:mooze_mobile/themes/app_surfaces.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import '../../../domain/entities/cross_chain_transfer.dart';
import '../../../domain/entities/sideshift_swap.dart';

/// The steps of [transfer], from the first to the one it reached.
///
/// The happy path: waiting for the deposit, deposit detected, conversion,
/// sending, completed. "Completed" is reached only in
/// [CrossChainPhase.completed]. A refund branches off after the deposit; an
/// expiry ends the wait for it; a problem stops the track where it
/// happened.
List<TxStep> crossChainTimelineSteps(
  AppLocalizations t,
  CrossChainTransfer transfer,
) => _phaseSteps(
  t,
  transfer.phase,
  sending: t.cross_chain_phase_sending,
  depositSeen: transfer.depositHash != null,
);

/// The steps of [swap], as [crossChainTimelineSteps] walks a send. The coin
/// goes to the wallet's own address, so the step before "completed" says
/// so.
List<TxStep> sideshiftSwapTimelineSteps(
  AppLocalizations t,
  SideshiftSwapTransfer swap,
) => _phaseSteps(
  t,
  swap.phase,
  sending: t.sideshift_swap_phase_sending,
  depositSeen: swap.depositHash != null,
);

/// The steps of [phase]. [sending] names the step of the payout;
/// [depositSeen] tells whether a problem came after SideShift saw the
/// deposit.
List<TxStep> _phaseSteps(
  AppLocalizations t,
  CrossChainPhase phase, {
  required String sending,
  required bool depositSeen,
}) {
  const done = TxStepState.done;
  const active = TxStepState.active;
  const upcoming = TxStepState.upcoming;
  const failed = TxStepState.failed;
  final awaiting = t.cross_chain_phase_awaiting_deposit;
  final detected = t.cross_chain_phase_deposit_detected;
  final path = [
    awaiting,
    detected,
    t.cross_chain_phase_processing,
    sending,
    t.cross_chain_phase_completed,
  ];

  List<TxStep> along(int reached) => [
    for (var i = 0; i < path.length; i++)
      TxStep(
        path[i],
        i < reached
            ? done
            : i == reached
            ? active
            : upcoming,
      ),
  ];

  return switch (phase) {
    CrossChainPhase.awaitingDeposit => along(0),
    CrossChainPhase.depositDetected => along(1),
    CrossChainPhase.processing => along(2),
    CrossChainPhase.sending => along(3),
    CrossChainPhase.completed => [
      for (final label in path) TxStep(label, done),
    ],
    CrossChainPhase.refunding => [
      TxStep(awaiting, done),
      TxStep(detected, done),
      TxStep(t.cross_chain_phase_refunding, active),
      TxStep(t.cross_chain_phase_refunded, upcoming),
    ],
    CrossChainPhase.refunded => [
      TxStep(awaiting, done),
      TxStep(detected, done),
      TxStep(t.cross_chain_phase_refunding, done),
      TxStep(t.cross_chain_phase_refunded, done),
    ],
    CrossChainPhase.expired => [
      TxStep(awaiting, done),
      TxStep(t.cross_chain_phase_expired, failed),
    ],
    CrossChainPhase.needsAttention => [
      TxStep(awaiting, done),
      if (depositSeen) TxStep(detected, done),
      TxStep(t.cross_chain_phase_needs_attention, failed),
    ],
    CrossChainPhase.failed => [TxStep(t.cross_chain_phase_failed, failed)],
  };
}

/// The color of [phase]: positive once completed, warning while it runs or
/// needs the user, error when it failed, and muted when it ended without
/// moving funds.
Color crossChainPhaseColor(BuildContext context, CrossChainPhase phase) =>
    switch (phase) {
      CrossChainPhase.completed => context.colors.positiveColor,
      CrossChainPhase.failed => context.colors.negativeColor,
      CrossChainPhase.expired ||
      CrossChainPhase.refunded => context.colors.textSecondary,
      _ => context.appColors.warning,
    };

/// The glyph of [phase] on its status disc.
IconData crossChainPhaseIcon(CrossChainPhase phase) => switch (phase) {
  CrossChainPhase.completed => Icons.check_rounded,
  CrossChainPhase.failed => Icons.close_rounded,
  CrossChainPhase.needsAttention => Icons.priority_high_rounded,
  CrossChainPhase.refunding ||
  CrossChainPhase.refunded => Icons.assignment_return_outlined,
  CrossChainPhase.expired => Icons.timer_off_outlined,
  _ => Icons.schedule_rounded,
};

/// The steps of a transfer, top to bottom, on a glass panel.
///
/// Five steps do not fit side by side on a phone with their labels, so the
/// track runs down the panel. Reached steps and the line to them take
/// [color]; the step in progress has a ring; a step that stopped the
/// transfer shows an exclamation mark.
class CrossChainTimeline extends StatelessWidget {
  const CrossChainTimeline({
    super.key,
    required this.steps,
    required this.color,
  });

  final List<TxStep> steps;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < steps.length; i++)
            _StepRow(
              step: steps[i],
              color: color,
              isLast: i == steps.length - 1,
              nextReached: i < steps.length - 1 && steps[i + 1].reached,
            ),
        ],
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.step,
    required this.color,
    required this.isLast,
    required this.nextReached,
  });

  final TxStep step;
  final Color color;
  final bool isLast;
  final bool nextReached;

  static const double _node = 22;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: step.label,
      value: step.state.name,
      excludeSemantics: true,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _node,
              child: Column(
                children: [
                  _Node(state: step.state, color: color),
                  if (!isLast)
                    Expanded(
                      child: Center(
                        child: Container(
                          width: 2,
                          margin: const EdgeInsets.symmetric(vertical: 3),
                          decoration: BoxDecoration(
                            color: nextReached
                                ? color
                                : AppSurfaces.hairline(context),
                            borderRadius: BorderRadius.circular(1),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 1, bottom: isLast ? 0 : 18),
                child: Text(
                  step.label,
                  style: context.textTheme.bodyMedium?.copyWith(
                    color: step.reached
                        ? context.colors.textPrimary
                        : context.colors.textSecondary,
                    fontWeight: step.state == TxStepState.upcoming
                        ? FontWeight.w500
                        : FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Node extends StatelessWidget {
  const _Node({required this.state, required this.color});

  final TxStepState state;
  final Color color;

  @override
  Widget build(BuildContext context) {
    const size = _StepRow._node;
    final black = context.colors.absoluteBlack;
    return switch (state) {
      TxStepState.done => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        child: Icon(Icons.check_rounded, size: 14, color: black),
      ),
      TxStepState.failed => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        child: Icon(Icons.priority_high_rounded, size: 14, color: black),
      ),
      TxStepState.active => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color.withValues(alpha: 0.16),
          border: Border.all(color: color, width: 2),
        ),
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
      ),
      TxStepState.upcoming => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: AppSurfaces.hairline(context), width: 2),
        ),
      ),
    };
  }
}
