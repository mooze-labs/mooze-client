import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/env.dart';

import '../presentation/providers/send/cross_chain_send_providers.dart';
import 'cross_chain_dev_samples.dart';
import 'cross_chain_preview_data.dart';
import 'cross_chain_providers.dart';

export 'cross_chain_preview_data.dart';

/// `--dart-define=CROSS_CHAIN_PREVIEW=true`, debug and profile only: the
/// cross-chain screens run on fake data, on any network, without the
/// backend. Nothing leaves the phone and the wallet is never touched. A
/// release build that sets the define refuses to start (`Env`).
const bool crossChainPreviewEnabled = !kReleaseMode && Env.crossChainPreview;

/// Provider overrides of the preview. The address rules stay the core's.
List<Override> crossChainPreviewOverrides() {
  final store = PreviewCrossChainStore();
  return [
    crossChainOnNetworkProvider.overrideWithValue(true),
    crossChainRepositoryProvider.overrideWithValue(
      PreviewCrossChainRepository(store),
    ),
    crossChainTrackerProvider.overrideWith((ref) async {
      final tracker = PreviewCrossChainTracker(store);
      ref.onDispose(tracker.dispose);
      return tracker;
    }),
    // 1,000 USDT, so the send form passes its balance check on a test
    // network where the wallet holds none.
    crossChainUsdtBalanceProvider.overrideWith(
      (ref) async => previewUsdtBalanceUnits,
    ),
  ];
}

const _ribbonMessage = 'PRÉVIA';
const _ribbonColor = Color(0xFFE65100);

/// The "PRÉVIA" ribbon over the whole app while the preview runs.
class CrossChainPreviewRibbon extends StatelessWidget {
  const CrossChainPreviewRibbon({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Banner(
    message: _ribbonMessage,
    location: BannerLocation.topEnd,
    textDirection: TextDirection.ltr,
    layoutDirection: TextDirection.ltr,
    color: _ribbonColor,
    child: child,
  );
}

/// The same "PRÉVIA" ribbon while the demo of the developer screen runs
/// ([crossChainDemoProvider]). Only the paint changes when the demo starts
/// or stops: [child], the whole app, keeps its state and its pages.
class CrossChainDemoRibbon extends ConsumerStatefulWidget {
  const CrossChainDemoRibbon({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CrossChainDemoRibbon> createState() =>
      _CrossChainDemoRibbonState();
}

class _CrossChainDemoRibbonState extends ConsumerState<CrossChainDemoRibbon> {
  final _painter = BannerPainter(
    message: _ribbonMessage,
    location: BannerLocation.topEnd,
    textDirection: TextDirection.ltr,
    layoutDirection: TextDirection.ltr,
    color: _ribbonColor,
  );

  @override
  void dispose() {
    _painter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: ref.watch(crossChainDemoProvider) ? _painter : null,
    child: widget.child,
  );
}
