import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/shared/entities/asset.dart';

import '../../providers/send_funds/send_validation_controller.dart';
import '../../providers/send_funds/address_provider.dart';
import '../../providers/send_funds/amount_provider.dart';
import '../../providers/send_funds/selected_asset_provider.dart';
import '../../providers/send_funds/transaction_loading_provider.dart';
import '../../providers/send_funds/drain_provider.dart';
import '../../providers/send_funds/fee_speed_provider.dart';
import '../fee_speed_selector.dart';

class AutoValidationListener extends ConsumerStatefulWidget {
  final Widget child;

  const AutoValidationListener({super.key, required this.child});

  @override
  ConsumerState<AutoValidationListener> createState() =>
      _AutoValidationListenerState();
}

class _AutoValidationListenerState
    extends ConsumerState<AutoValidationListener> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _validateTransaction();
    });
  }

  bool _checkScheduled = false;

  /// Checks the form once the edit has landed.
  ///
  /// The listeners below run while the provider that changed notifies,
  /// before the providers derived from it (the clean address, the final
  /// amount, MAX) know of the change: a check started right there read the
  /// previous address or amount. Edits of one event share one check.
  void _validateTransaction() {
    if (_checkScheduled) return;
    _checkScheduled = true;
    scheduleMicrotask(() {
      _checkScheduled = false;
      if (!mounted) return;
      ref.read(transactionPreparationControllerProvider.notifier).reset();
      ref.read(sendValidationControllerProvider.notifier).validateTransaction();
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(addressStateProvider, (previous, current) {
      if (previous != current) {
        _validateTransaction();
      }
    });

    ref.listen<int>(amountStateProvider, (previous, current) {
      if (previous != current) {
        _validateTransaction();
      }
    });

    ref.listen<int>(finalAmountProvider, (previous, current) {
      if (previous != current) {
        _validateTransaction();
      }
    });

    ref.listen<Asset>(selectedAssetProvider, (previous, current) {
      if (previous != current) {
        _validateTransaction();
      }
    });

    ref.listen<bool>(isDrainTransactionProvider, (previous, current) {
      if (previous != current) {
        _validateTransaction();
      }
    });

    // A new fee rate changes the fee of a Bitcoin send, so the balance check
    // runs again.
    ref.listen<FeeSpeed>(feeSpeedProvider, (previous, current) {
      if (previous != current) {
        _validateTransaction();
      }
    });

    ref.listen<double?>(customFeeRateProvider, (previous, current) {
      if (previous != current) {
        _validateTransaction();
      }
    });

    return widget.child;
  }
}
