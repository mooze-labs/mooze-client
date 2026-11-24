import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/features/pix/hub/presentation/widgets/pix_icon_well.dart';
import 'package:mooze_mobile/features/pix/shared/presentation/widgets/pix_icons.dart';
import 'package:mooze_mobile/features/settings/presentation/providers/advanced_settings_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/fee_speed_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_asset_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/providers/send_funds/selected_network_provider.dart';
import 'package:mooze_mobile/features/wallet/presentation/widgets/fee_speed_selector.dart';
import 'package:mooze_mobile/l10n/generated/app_localizations.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';
import 'package:mooze_mobile/features/wallet/domain/payment_request_parser.dart';
import 'package:mooze_mobile/shared/widgets/motion/size_fade_switcher.dart';
import 'package:mooze_mobile/shared/widgets/motion/skeleton.dart';
import 'package:mooze_mobile/themes/theme_context_x.dart';

import 'custom_fee_rate_option.dart';
import 'send_flow_parts.dart';

/// The fee speed choice of a Bitcoin on-chain send.
///
/// It shows only for BTC on the Bitcoin network. While the fee rates load,
/// a skeleton of the segmented control holds its place. With the custom fee
/// setting on, a custom rate follows the speeds: it replaces the selected
/// speed until the user picks a speed again.
///
/// The speeds show the rates that the send uses
/// ([bitcoinSendFeeEstimateProvider]). When no fee source answers, a notice
/// says that the send waits for the rate, and a tap asks again. A field
/// under it takes a rate typed by hand ([ManualFeeRateOption]), since there
/// are no rates for the editor, whatever the custom fee setting: the
/// setting chooses whether a custom rate is offered next to the speeds,
/// and must never leave a send with no rate at all. The rate stays when
/// the sources answer again, with the custom rate row to show and change
/// it, until the user picks a speed.
class FeeSpeedSelectionWidget extends ConsumerWidget {
  const FeeSpeedSelectionWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SizeFadeSwitcher(child: _content(context, ref));
  }

  Widget _content(BuildContext context, WidgetRef ref) {
    const none = SizedBox(key: ValueKey('none'), width: double.infinity);
    final asset = ref.watch(selectedAssetProvider);
    final blockchain = ref.watch(selectedNetworkProvider);
    final selectedSpeed = ref.watch(feeSpeedProvider);
    final customRate = ref.watch(customFeeRateProvider);
    final customEnabled = ref.watch(sendCustomFeeEnabledProvider);

    if (asset != Asset.btc || blockchain != PaymentNetwork.bitcoin) {
      return none;
    }

    // A new attempt shows the skeleton too, not the last failure.
    final rates = ref.watch(bitcoinSendFeeEstimateProvider);
    if (rates.isLoading) {
      return const Padding(
        key: ValueKey('loading'),
        padding: EdgeInsets.only(top: 28),
        child: _FeeSpeedSkeleton(),
      );
    }

    final estimate = rates.valueOrNull;
    if (estimate == null) {
      return Padding(
        key: const ValueKey('unavailable'),
        padding: const EdgeInsets.only(top: 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _FeeUnavailableNotice(
              onRetry: () => ref.invalidate(bitcoinSendFeeEstimateProvider),
            ),
            const SizedBox(height: 12),
            ManualFeeRateOption(
              rate: customRate,
              onChanged: (rate) =>
                  ref.read(customFeeRateProvider.notifier).state = rate,
            ),
          ],
        ),
      );
    }

    return Padding(
      key: const ValueKey('selector'),
      padding: const EdgeInsets.only(top: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FeeSpeedSelector(
            // A custom rate leaves no speed selected.
            selectedSpeed: customRate == null ? selectedSpeed : null,
            lowFeeLoading: true,
            onSpeedChanged: (speed) {
              ref.read(feeSpeedProvider.notifier).state = speed;
              ref.read(customFeeRateProvider.notifier).state = null;
            },
            lowFeeSatPerVByte: estimate.lowFeeSatPerVByte,
            mediumFeeSatPerVByte: estimate.mediumFeeSatPerVByte,
            fastFeeSatPerVByte: estimate.fastFeeSatPerVByte,
          ),
          // A rate typed by hand while no source answered stays on screen,
          // where it can change, also with the setting off.
          if (customEnabled || customRate != null)
            CustomFeeRateOption(
              rate: customRate,
              estimate: estimate,
              onChanged: (rate) =>
                  ref.read(customFeeRateProvider.notifier).state = rate,
            ),
        ],
      ),
    );
  }
}

/// The shape of [FeeSpeedSelector] while the fee rates load: the title, and
/// the glass track at its height, so nothing moves when the rates arrive.
class _FeeSpeedSkeleton extends StatelessWidget {
  const _FeeSpeedSkeleton();

  /// Height of the track of three speeds at the default text size.
  static const double _trackHeight = 82;

  @override
  Widget build(BuildContext context) {
    return SkeletonShimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 3),
            child: SkeletonBox(width: 140, height: 14),
          ),
          const SizedBox(height: 10),
          SkeletonBox(
            width: double.infinity,
            height: _trackHeight,
            radius: FeeSpeedSelector.radius.topLeft.x,
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

/// Says that no fee source answered and that the send waits for a rate or
/// for one typed by hand. The whole notice asks again.
class _FeeUnavailableNotice extends StatelessWidget {
  const _FeeUnavailableNotice({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = AppLocalizations.of(context);
    final linkColor = context.colors.textPrimary;
    return Semantics(
      button: true,
      liveRegion: true,
      child: SendNotice(
        icon: PixIcons.warning,
        tone: PixTone.negative,
        title: t.wallet_fee_unavailable_title,
        message: t.wallet_fee_unavailable_body_manual,
        onTap: onRetry,
        body: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            t.common_retry,
            style: context.textTheme.labelLarge?.copyWith(
              color: linkColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
