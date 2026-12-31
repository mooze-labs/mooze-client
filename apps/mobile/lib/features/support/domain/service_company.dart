/// A company outside Mooze that runs some operations of the wallet.
enum ServiceCompany {
  sideshift('SideShift'),
  sideswap('SideSwap');

  const ServiceCompany(this.displayName);

  /// The company's name, the same in every language.
  final String displayName;
}

/// An operation of the wallet that a company outside Mooze runs.
enum ServiceOperation {
  /// USDT on Liquid sent as USDT or USDC to another network.
  crossChainSend(ServiceCompany.sideshift),

  /// BTC against USDt or DePix.
  sideshiftSwap(ServiceCompany.sideshift),

  /// Liquid assets among themselves, on the SideSwap market.
  liquidSwap(ServiceCompany.sideswap),

  /// BTC against L-BTC.
  peg(ServiceCompany.sideswap);

  const ServiceOperation(this.company);

  final ServiceCompany company;
}

/// The deposit that paid an operation: what the support of the company
/// needs to find it. Both are public data of the blockchain.
class SupportDeposit {
  const SupportDeposit({this.txid, this.address});

  final String? txid;
  final String? address;

  bool get isEmpty => (txid ?? '').isEmpty && (address ?? '').isEmpty;
}

/// How to reach the support of a company.
class SupportContact {
  const SupportContact({required this.url, this.email});

  /// Opens the support: a page, or an email already addressed.
  final Uri url;

  /// The address, when the support answers by email.
  final String? email;

  /// The support of [company], as its own site publishes it.
  ///
  /// SideShift answers by email or in a chat. The link of the chat carries
  /// the SideShift id of the order, which the app never shows nor sends:
  /// anyone with it could redirect a refund. The email gives the [deposit]
  /// instead, and says why the id is missing. It is in English, for the
  /// people who read it.
  factory SupportContact.of(ServiceCompany company, {SupportDeposit? deposit}) {
    switch (company) {
      case ServiceCompany.sideswap:
        return SupportContact(url: Uri.https('sideswap.io', '/support/'));
      case ServiceCompany.sideshift:
        const email = 'help@sideshift.ai';
        final body = [
          'Hello,',
          '',
          'I need help with an operation made in the Mooze wallet, which does '
              'not show the shift ID.',
          '',
          'Deposit transaction: ${deposit?.txid ?? ''}',
          'Deposit address: ${deposit?.address ?? ''}',
          '',
          'What happened: ',
        ].join('\r\n');
        return SupportContact(
          email: email,
          url: Uri(
            scheme: 'mailto',
            path: email,
            // Not `queryParameters`: it writes a space as "+", which the
            // email apps show as it is.
            query:
                'subject=${Uri.encodeComponent('Help with a shift')}'
                '&body=${Uri.encodeComponent(body)}',
          ),
        );
    }
  }
}
