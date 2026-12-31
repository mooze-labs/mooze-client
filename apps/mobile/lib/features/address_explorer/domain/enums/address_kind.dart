/// What the wallet uses an address for: to be paid, or to take back the
/// change of its own sends. Each kind has its own indexes.
enum AddressKind { receive, change }
