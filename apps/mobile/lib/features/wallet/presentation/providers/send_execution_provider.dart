import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fpdart/fpdart.dart';
import 'package:mooze_mobile/domain/entities/chain.dart';
import 'package:mooze_mobile/features/wallet/domain/entities.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';

import 'wallet_provider.dart';

/// A send that was confirmed, and its outcome once known.
class SendExecution {
  const SendExecution({required this.psbt, this.result, this.handled = false});

  final PartiallySignedTransaction psbt;

  /// `null` while the broadcast runs.
  final Either<WalletError, Transaction>? result;

  /// A screen showed the outcome.
  final bool handled;

  bool get running => result == null;

  /// The wallet whose coins the send spends.
  ChainId get wallet =>
      psbt.blockchain == Blockchain.bitcoin ? ChainId.bitcoin : ChainId.liquid;
}

/// The confirmed send, kept alive apart from its screens.
///
/// The review starts the broadcast here. If the review goes away before the
/// outcome arrives (the system removed it, the user locked the phone), the
/// outcome stays here and the root `SendOutcomeListener` shows it.
final sendExecutionProvider =
    NotifierProvider<SendExecutionNotifier, SendExecution?>(
      SendExecutionNotifier.new,
    );

class SendExecutionNotifier extends Notifier<SendExecution?> {
  @override
  SendExecution? build() => null;

  /// Broadcasts [psbt] once. A second call while one runs does nothing.
  Future<Either<WalletError, Transaction>> run(
    PartiallySignedTransaction psbt,
  ) async {
    if (state?.running ?? false) {
      return const Left(
        WalletError(
          WalletErrorType.transactionFailed,
          'a send is already in progress',
        ),
      );
    }
    state = SendExecution(psbt: psbt);
    Either<WalletError, Transaction> result;
    try {
      final controller = await ref.read(walletControllerProvider.future);
      result = await controller.fold(
        (error) async => Left(error),
        (c) => c.confirmTransaction(psbt: psbt).run(),
      );
    } catch (e) {
      // The repository turns failures into values; a throw here may come
      // after the broadcast started, so it is never a plain failure.
      result = Left(
        WalletError(WalletErrorType.submissionUnknown, e.toString()),
      );
    }
    state = SendExecution(psbt: psbt, result: result);
    return result;
  }

  /// A screen showed the outcome; the root listener leaves it.
  void markHandled() {
    final current = state;
    if (current == null || current.result == null || current.handled) return;
    state = SendExecution(
      psbt: current.psbt,
      result: current.result,
      handled: true,
    );
  }
}
