import '../entities/chain.dart';
import '../entities/fee_bump.dart';
import '../entities/payjoin_refusal.dart';

/// Sealed root of all domain-level failures. No exceptions cross layer
/// boundaries — every async API returns `Either<Failure, T>`.
sealed class Failure {
  const Failure(this.message, {this.cause, this.stackTrace});
  final String message;
  final Object? cause;
  final StackTrace? stackTrace;

  @override
  String toString() => '$runtimeType($message)';
}

class BootFailure extends Failure {
  const BootFailure(super.message,
      {required this.phase, super.cause, super.stackTrace});
  final String phase;
}

class SyncFailure extends Failure {
  const SyncFailure(super.message,
      {required this.chain, super.cause, super.stackTrace});
  final ChainId chain;
}

/// What a failed send says about its outcome.
enum ServiceFailureKind {
  general,

  /// The broadcast may or may not have reached the network. Never a plain
  /// failure: the send must not be retried as a new transaction.
  submissionUnknown,

  /// The fee rose above the approved maximum; nothing was signed.
  feeLimitExceeded,

  /// The recipient amount differs from the approved one; nothing was
  /// signed.
  amountChanged,

  /// The reviewed send can no longer be signed as reviewed (expired, the
  /// wallet changed, a coin is spent or reserved); nothing was signed.
  draftStale,

  /// The wallet does not bump the fee of this transaction, or not at this
  /// rate; nothing was signed. [ServiceFailure.feeBumpRefusal] says why.
  feeBumpRefused,

  /// A PayJoin through SideSwap was refused; nothing was signed.
  /// [ServiceFailure.payjoinRefusal] says why.
  payjoinRejected,
}

class ServiceFailure extends Failure {
  const ServiceFailure(super.message,
      {required this.chain,
      this.kind = ServiceFailureKind.general,
      this.feeBumpRefusal,
      this.payjoinRefusal,
      super.cause,
      super.stackTrace});
  final ChainId chain;
  final ServiceFailureKind kind;

  /// Why a fee bump was refused, for [ServiceFailureKind.feeBumpRefused].
  final FeeBumpRefusal? feeBumpRefusal;

  /// Why a PayJoin was refused, for [ServiceFailureKind.payjoinRejected].
  final PayjoinRefusal? payjoinRefusal;
}

class StorageFailure extends Failure {
  const StorageFailure(super.message, {super.cause, super.stackTrace});
}

class CredentialFailure extends Failure {
  const CredentialFailure(super.message, {super.cause, super.stackTrace});
}

class SessionFailure extends Failure {
  const SessionFailure(super.message, {super.cause, super.stackTrace});
}

class PlatformFailure extends Failure {
  const PlatformFailure(super.message, {super.cause, super.stackTrace});
}

/// Generic catch-all for unexpected errors. Prefer the typed variants above.
class UnexpectedFailure extends Failure {
  const UnexpectedFailure(super.message, {super.cause, super.stackTrace});
}
