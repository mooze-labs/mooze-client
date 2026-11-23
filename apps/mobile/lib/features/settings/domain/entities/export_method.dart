enum ExportMethod { email, share }

/// What the user chose in the export dialog.
class ExportLogsChoice {
  const ExportLogsChoice(this.method, {this.includeAmounts = false});

  final ExportMethod method;

  /// The export keeps amounts and balances. Off unless the user turns it on.
  final bool includeAmounts;
}
