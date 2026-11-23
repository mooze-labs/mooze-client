import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mooze_mobile/app/di/v2_providers.dart'
    show bitcoinWalletServiceProvider;
import 'package:mooze_mobile/domain/entities/fee_bump.dart';
import 'package:mooze_mobile/features/wallet/domain/entities/transaction.dart';
import 'package:mooze_mobile/features/wallet/domain/enums/blockchain.dart';

/// Whether the details of [tx] may offer to speed it up: an unconfirmed
/// Bitcoin send. Whether it signals replaceability and spends only this
/// wallet's coins is the core's to say, through [feeBumpQuoteProvider].
bool mayBumpFee(Transaction tx) =>
    tx.blockchain == Blockchain.bitcoin &&
    tx.type == TransactionType.send &&
    tx.status == TransactionStatus.pending;

/// What a fee bump of the transaction [txid] starts from, or null when the
/// wallet does not bump it: confirmed, not replaceable (BIP125), not a send
/// of this wallet, a peg-in funding, or a wallet that is not ready.
final feeBumpQuoteProvider = FutureProvider.autoDispose
    .family<FeeBumpQuote?, String>((ref, txid) async {
      final service = ref.watch(bitcoinWalletServiceProvider);
      final result = await service.feeBumpQuote(txid);
      return result.fold((_) => null, (quote) => quote);
    });
