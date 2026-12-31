import 'service_company.dart';
import 'support_case.dart';

/// How to reach the support of a company.
///
/// The emails are in English, for the people who read them.
class SupportContact {
  const SupportContact({required this.url, this.email, this.page});

  /// Opens the support: a page, or an email already addressed.
  final Uri url;

  /// The address, when the support answers by email.
  final String? email;

  /// The page of the support, when it has one besides the email.
  final Uri? page;

  /// The support of the company that runs [operation], as its own site
  /// publishes it. The email opens with the data of [supportCase].
  factory SupportContact.of(
    ServiceOperation operation, {
    SupportCase? supportCase,
  }) => switch (operation.company) {
    ServiceCompany.sideswap => _sideswap(operation, supportCase),
    ServiceCompany.sideshift => _sideshift(supportCase),
  };

  /// SideSwap answers by email and on a page. Without an operation to write
  /// about, the page serves better than an email with no data.
  static SupportContact _sideswap(ServiceOperation operation, SupportCase? c) {
    final page = Uri.https('sideswap.io', '/support/');
    if (c == null || c.isEmpty) return SupportContact(url: page);
    const email = 'hello@sideswap.io';
    final kind = operation == ServiceOperation.peg ? 'Peg' : 'Swap';
    final (sent, received) = (c.sent, c.received);
    return SupportContact(
      email: email,
      page: page,
      url: _mailto(email, 'Help with a ${kind.toLowerCase()}', [
        'I need help with an operation made in the Mooze wallet.',
        '',
        sent == null || received == null
            ? 'Operation: $kind'
            : 'Operation: $kind, $sent for $received',
        // Without a value there is no line: an empty one reads as an error.
        ?_line('Date', _utc(c.date)),
        ?_line('Transaction', c.txid),
        ?_line('Order ID', c.orderId),
        ?_line('Quote ID', c.quoteId),
        ?_line('Deposit address', c.address),
      ]),
    );
  }

  /// SideShift answers by email or in a chat. The link of the chat carries
  /// the SideShift id of the order, which the app never shows nor sends:
  /// anyone with it could redirect a refund. The email gives the deposit
  /// instead, and says why the id is missing.
  static SupportContact _sideshift(SupportCase? c) {
    const email = 'help@sideshift.ai';
    return SupportContact(
      email: email,
      url: _mailto(email, 'Help with a shift', [
        'I need help with an operation made in the Mooze wallet, which does '
            'not show the shift ID.',
        '',
        // Empty lines stay, for the user to fill in.
        'Deposit transaction: ${c?.txid ?? ''}',
        'Deposit address: ${c?.address ?? ''}',
      ]),
    );
  }

  static Uri _mailto(String email, String subject, List<String> lines) {
    final body = ['Hello,', '', ...lines, '', 'What happened: '].join('\r\n');
    return Uri(
      scheme: 'mailto',
      path: email,
      // Not `queryParameters`: it writes a space as "+", which the email
      // apps show as it is.
      query:
          'subject=${Uri.encodeComponent(subject)}'
          '&body=${Uri.encodeComponent(body)}',
    );
  }

  static String? _line(String label, String? value) =>
      value == null || value.isEmpty ? null : '$label: $value';

  /// [date] as "2026-11-24 13:05 UTC": the support is in another time zone.
  static String? _utc(DateTime? date) => date == null
      ? null
      : '${date.toUtc().toIso8601String().substring(0, 16).replaceFirst('T', ' ')}'
            ' UTC';
}
