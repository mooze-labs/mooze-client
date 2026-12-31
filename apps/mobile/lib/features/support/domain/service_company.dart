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
