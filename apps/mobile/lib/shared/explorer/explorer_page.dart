/// The page of a transaction on a public block explorer.
class ExplorerPage {
  const ExplorerPage({
    required this.name,
    required this.url,
    this.check,
    this.alternatives = const [],
  });

  /// What the link says it opens: the explorer, for example "Tronscan", or
  /// the network when one of several explorers opens.
  final String name;
  final Uri url;

  /// An address of the explorer that answers while it works. It carries
  /// nothing of the user. Null for an explorer the app does not check.
  final Uri? check;

  /// The same transaction on other explorers, the preferred first, for when
  /// this one does not answer.
  final List<ExplorerPage> alternatives;
}
