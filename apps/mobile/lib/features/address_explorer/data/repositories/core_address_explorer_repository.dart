import 'package:fpdart/fpdart.dart';
import 'package:mooze_core_bridge/mooze_core_bridge.dart';

import 'package:mooze_mobile/features/address_explorer/domain/entities/address_match.dart';
import 'package:mooze_mobile/features/address_explorer/domain/entities/address_utxo.dart';
import 'package:mooze_mobile/features/address_explorer/domain/entities/wallet_address.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_chain.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_kind.dart';
import 'package:mooze_mobile/features/address_explorer/domain/enums/address_status.dart';
import 'package:mooze_mobile/features/address_explorer/domain/repositories/address_explorer_repository.dart';
import 'package:mooze_mobile/features/wallet/domain/errors.dart';
import 'package:mooze_mobile/infra/core/core_dto_mapper.dart';

/// Addresses asked of the core at once. The list ends at the first batch
/// that the wallet never used: far past the 20 of its own scan.
const int kCoreAddressBatch = 200;

/// New addresses listed after the last used one.
const int kCoreNewAddresses = 50;

/// Unused addresses per chain that the Liquid ownership probe derives, past
/// the last used one. An address of the history needs none.
const int kCoreLiquidOwnershipScanLimit = 200;

/// How the core derives the addresses of one chain.
typedef _DeriveAddresses =
    Future<List<DerivedAddressDto>> Function({
      required KeychainDto keychain,
      required int start,
      required int count,
    });

KeychainDto _keychainOf(AddressKind kind) => switch (kind) {
  AddressKind.receive => KeychainDto.external_,
  AddressKind.change => KeychainDto.internal,
};

AddressKind _kindOf(KeychainDto keychain) => switch (keychain) {
  KeychainDto.external_ => AddressKind.receive,
  KeychainDto.internal => AddressKind.change,
};

/// [AddressExplorerRepository] over mooze-core.
///
/// Reproduces the outputs of `AddressExplorerRepositoryImpl` with the core
/// calls instead of the BDK and LWK handles. The core wallets must be
/// connected; the Core* wallet services connect them at boot.
class CoreAddressExplorerRepository implements AddressExplorerRepository {
  CoreAddressExplorerRepository({required MoozeCore core}) : _core = core;

  final MoozeCore _core;

  // ────────────────────────────────────────────────────────────────────
  // Bitcoin
  // ────────────────────────────────────────────────────────────────────

  @override
  TaskEither<WalletError, List<WalletAddress>> listBitcoinAddresses(
    AddressKind kind,
  ) {
    return _run(() async {
      final utxos = await _core.bitcoinUnspentOutputs();
      return _rows(
        AddressChain.bitcoin,
        kind,
        _core.bitcoinDerivedAddresses,
        utxos,
        keyOfAddress: (a) => a.scriptHex,
        keyOfUtxo: (u) => u.scriptHex,
      );
    });
  }

  @override
  TaskEither<WalletError, List<AddressUtxo>> listBitcoinUtxos() {
    return _run(() async {
      final utxos = await _core.bitcoinUnspentOutputs();
      return [for (final u in utxos) _utxo(AddressChain.bitcoin, u.address, u)];
    });
  }

  @override
  TaskEither<WalletError, AddressMatch> isOwnedBitcoinAddress(String address) {
    return TaskEither(() async {
      try {
        final owned = await _core.bitcoinIsMine(address: address);
        if (owned == null) return Either.right(AddressMatch.notOwned(address));

        final derived = (await _core.bitcoinDerivedAddresses(
          keychain: owned.keychain,
          start: owned.index,
          count: 1,
        )).single;
        final utxos = (await _core.bitcoinUnspentOutputs())
            .where((u) => u.scriptHex == derived.scriptHex)
            .map((u) => _utxo(AddressChain.bitcoin, address, u))
            .toList();
        return Either.right(
          AddressMatch.owned(
            address: address,
            chain: AddressChain.bitcoin,
            // As before, "used" comes from the history only, not the UTXOs.
            status: derived.used ? AddressStatus.used : AddressStatus.unused,
            kind: _kindOf(owned.keychain),
            derivationIndex: owned.index,
            utxos: utxos,
          ),
        );
      } catch (_) {
        // A malformed or wrong-network address is "not owned", so the
        // multi-chain probe can fall back to Liquid.
        return Either.right(AddressMatch.notOwned(address));
      }
    });
  }

  @override
  TaskEither<WalletError, WalletAddress> getNextUnusedBitcoinAddress() {
    return _run(() async {
      // The core walks past used addresses, reveals up to the result and
      // persists, as `nextFreshReceiveAddress` did.
      final next = await _core.bitcoinNextUnusedAddress();
      return WalletAddress(
        address: next.address,
        chain: AddressChain.bitcoin,
        status: AddressStatus.unused,
        derivationIndex: next.index,
      );
    });
  }

  // ────────────────────────────────────────────────────────────────────
  // Liquid
  // ────────────────────────────────────────────────────────────────────

  @override
  TaskEither<WalletError, List<WalletAddress>> listLiquidAddresses(
    AddressKind kind,
  ) {
    return _run(() async {
      final utxos = await _core.liquidUnspentOutputs();
      return _rows(
        AddressChain.liquid,
        kind,
        _core.liquidDerivedAddresses,
        utxos,
        keyOfAddress: (a) => a.unconfidential ?? a.address,
        keyOfUtxo: (u) => u.unconfidential ?? u.address,
      );
    });
  }

  @override
  TaskEither<WalletError, List<AddressUtxo>> listLiquidUtxos() {
    return _run(() async {
      final utxos = await _core.liquidUnspentOutputs();
      return [for (final u in utxos) _utxo(AddressChain.liquid, u.address, u)];
    });
  }

  @override
  TaskEither<WalletError, AddressMatch> isOwnedLiquidAddress(String address) {
    return TaskEither(() async {
      try {
        final owned = await _core.liquidIsMine(
          address: address,
          scanLimit: kCoreLiquidOwnershipScanLimit,
        );
        if (owned == null) return Either.right(AddressMatch.notOwned(address));
        final derived = (await _core.liquidDerivedAddresses(
          keychain: owned.keychain,
          start: owned.index,
          count: 1,
        )).single;
        final standard = derived.unconfidential ?? derived.address;
        final utxos = (await _core.liquidUnspentOutputs())
            .where((u) => (u.unconfidential ?? u.address) == standard)
            .map((u) => _utxo(AddressChain.liquid, address, u))
            .toList();
        final used = utxos.isNotEmpty || derived.used;
        return Either.right(
          AddressMatch.owned(
            address: address,
            chain: AddressChain.liquid,
            status: used ? AddressStatus.used : AddressStatus.unused,
            kind: _kindOf(owned.keychain),
            derivationIndex: owned.index,
            utxos: utxos,
          ),
        );
      } catch (_) {
        // Any validation or core error is "not owned", as before.
        return Either.right(AddressMatch.notOwned(address));
      }
    });
  }

  @override
  TaskEither<WalletError, WalletAddress> getNextUnusedLiquidAddress() {
    return _run(() async {
      // LWK's last unused address plus a history check. Reveals nothing.
      final next = await _core.liquidNextUnusedAddress();
      return WalletAddress(
        address: next.address,
        chain: AddressChain.liquid,
        status: next.used ? AddressStatus.used : AddressStatus.unused,
        derivationIndex: next.index,
      );
    });
  }

  // ────────────────────────────────────────────────────────────────────
  // Helpers
  // ────────────────────────────────────────────────────────────────────

  TaskEither<WalletError, T> _run<T>(Future<T> Function() body) {
    return TaskEither.tryCatch(
      body,
      (err, _) => WalletError(
        WalletErrorType.sdkError,
        err is CoreError ? coreErrorMessage(err) : err.toString(),
      ),
    );
  }

  /// The addresses of [kind], each with those of the [utxos] it holds.
  ///
  /// An address is used if it holds a UTXO or the core reports history
  /// for it. `receivedSats` is the sum of the current UTXOs, as before.
  Future<List<WalletAddress>> _rows(
    AddressChain chain,
    AddressKind kind,
    _DeriveAddresses derive,
    List<WalletUtxoDto> utxos, {
    required String Function(DerivedAddressDto) keyOfAddress,
    required String Function(WalletUtxoDto) keyOfUtxo,
  }) async {
    final byKey = <String, List<WalletUtxoDto>>{};
    for (final u in utxos) {
      byKey.putIfAbsent(keyOfUtxo(u), () => []).add(u);
    }
    WalletAddress row(DerivedAddressDto a) {
      final us = (byKey[keyOfAddress(a)] ?? const <WalletUtxoDto>[])
          .map((u) => _utxo(chain, a.address, u))
          .toList();
      return WalletAddress(
        address: a.address,
        chain: chain,
        kind: kind,
        status: us.isNotEmpty || a.used
            ? AddressStatus.used
            : AddressStatus.unused,
        derivationIndex: a.index,
        receivedSats: us.fold<BigInt>(BigInt.zero, (s, u) => s + u.value),
        utxos: us,
      );
    }

    final keychain = _keychainOf(kind);
    // Money past a long run of new addresses, as when the payer took their
    // time, is still listed.
    final furthest = utxos
        .where((u) => u.keychain == keychain)
        .fold(-1, (last, u) => u.index > last ? u.index : last);
    final rows = <WalletAddress>[];
    var ended = false;
    while (!ended) {
      final batch = await derive(
        keychain: keychain,
        start: rows.length,
        count: kCoreAddressBatch,
      );
      rows.addAll(batch.map(row));
      ended =
          batch.isEmpty ||
          (rows.length > furthest && !batch.any((a) => a.used));
    }
    final lastUsed = rows.lastIndexWhere((a) => a.isUsed);
    return rows.take(lastUsed + 1 + kCoreNewAddresses).toList(growable: false);
  }

  AddressUtxo _utxo(AddressChain chain, String address, WalletUtxoDto u) {
    return AddressUtxo(
      address: address,
      chain: chain,
      outpoint: '${u.txid}:${u.vout}',
      value: u.amountSat,
      assetId: u.assetId,
      // NOTE(core): the old implementation reported every UTXO as
      // confirmed. Kept; `u.confirmationHeight` holds the real state.
      confirmed: true,
    );
  }
}
