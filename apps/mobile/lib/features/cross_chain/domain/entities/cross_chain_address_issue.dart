/// Why a pasted address cannot be used on the chosen network.
enum CrossChainAddressIssue {
  empty,

  /// Spaces or line breaks inside: a copy error. Never trimmed silently.
  whitespace,

  /// A valid address of another network, for example TRON for Solana.
  otherNetwork,
  malformed,

  /// A Liquid address: that is a normal send, not a cross-chain one.
  liquid,
}
