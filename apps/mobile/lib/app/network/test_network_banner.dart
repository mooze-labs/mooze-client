import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_network.dart';

/// Marks every screen of a test-network build with the name of its network
/// in a corner ribbon, so nobody takes it for the production app. On
/// mainnet it adds nothing. The ribbon only paints: taps go through.
class TestNetworkBanner extends ConsumerWidget {
  const TestNetworkBanner({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final network = ref.watch(appNetworkProvider);
    if (!network.isTest) return child;
    return Banner(
      message: network.name.toUpperCase(),
      location: BannerLocation.topEnd,
      color: Colors.deepOrange,
      child: child,
    );
  }
}
